import Foundation
import os.log
import SwiftUI
import UIKit

/// Adapts a `@Sendable` closure to the UniFFI `AnalysisProgressListener`
/// protocol (which requires AnyObject + Sendable).
private final class AnalysisListenerAdapter: AnalysisProgressListener, @unchecked Sendable {
    private let handler: @Sendable (UInt32, UInt32) -> Void

    init(_ handler: @escaping @Sendable (UInt32, UInt32) -> Void) {
        self.handler = handler
    }

    func onProgress(completed: UInt32, total: UInt32) {
        handler(completed, total)
    }
}

/// One step in the game-browsing navigation stack. The route chain is
/// persisted at its last step so a cold launch can resume the same game
/// review instead of dumping the user on the home screen.
enum GameRoute: Hashable {
    /// A profile's game list.
    case games(String)
    /// One game's review board (profile id, game id).
    case review(String, String)
    /// Play a game against the engine (no account needed).
    case play
    /// Scout an opponent before a game (no account needed).
    case scout
    /// One scout family's games (family key), from the in-memory scout
    /// session on AppModel. Game reviews push inline from the family list,
    /// so no per-game route is needed.
    case scoutFamily(String)
}

/// Per-profile sync/download status surfaced in the UI.
enum SyncState: Equatable {
    case idle
    case syncing(String)
    case downloading(fraction: Double, games: Int)
    /// The analyze-everything queue is running: `done` of `total` games
    /// handled (skipped-fresh games count as done).
    case analyzing(done: Int, total: Int)
    case error(String)
}

/// Per-game analysis status surfaced in the UI.
enum AnalysisState: Equatable {
    case none
    case running(fraction: Double)
    case complete
    case failed(String)

    static func == (lhs: AnalysisState, rhs: AnalysisState) -> Bool {
        switch (lhs, rhs) {
        case (.none, .none), (.complete, .complete): return true
        case let (.running(a), .running(b)): return a == b
        case let (.failed(a), .failed(b)): return a == b
        default: return false
        }
    }
}

struct AnalysisSettings {
    static let movetimeDefaults: [String: UInt64] = ["Quick (100 ms)": 100, "Normal (1 s)": 1_000, "Deep (10 s)": 10_000]

    static let defaultSpeedName = "Normal (1 s)"

    /// Speed names from older versions, mapped to their successors so a
    /// stored choice survives the rename instead of resetting to Normal.
    /// Mapping is by slot (Quick->Quick, etc.), so a stored choice keeps its
    /// slot's new budget rather than following an old millisecond value.
    static let legacySpeedNames: [String: String] = [
        "Quick (400 ms)": "Quick (100 ms)",
        "Quick (1 s)": "Quick (100 ms)",
        "Normal (1.2 s)": "Normal (1 s)",
        "Normal (3 s)": "Normal (1 s)",
        "Deep (3.6 s)": "Deep (10 s)",
        "Deep (5 s)": "Deep (10 s)",
    ]

    /// Analysis speed per position.
    static var movetimeMs: UInt64 {
        get {
            // Through speedName so a migrated legacy choice resolves to its
            // successor's budget, matching what the picker shows.
            return movetimeDefaults[speedName] ?? movetimeDefaults[defaultSpeedName]!
        }
        set {
            let name = movetimeDefaults.first(where: { $0.value == newValue })?.key ?? defaultSpeedName
            UserDefaults.standard.set(name, forKey: "analysisSpeed")
        }
    }

    static var speedName: String {
        // Names from older versions are migrated forward; unknown names
        // fall back to the default.
        let raw = UserDefaults.standard.string(forKey: "analysisSpeed") ?? defaultSpeedName
        if let mapped = legacySpeedNames[raw] { return mapped }
        return movetimeDefaults[raw] == nil ? defaultSpeedName : raw
    }

    // MARK: Per-game overrides

    /// Per-game analysis speeds, keyed by analysis key ("platform/gameId").
    /// Stored separately from the games themselves: game records are
    /// replaced wholesale on re-download, but an id is stable, so an
    /// override survives syncs. Not part of the backup file.
    private static let overridesKey = "analysisSpeedOverrides"

    private static func overrideDict() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: overridesKey) as? [String: String] ?? [:]
    }

    /// The whole override table in one read — for bulk work (the analyze
    /// estimate) that would otherwise hit UserDefaults per game.
    static func overridesSnapshot() -> [String: String] {
        overrideDict()
    }

    /// The game's own speed choice, if it has one (legacy names migrate).
    static func speedOverride(gameKey: String) -> String? {
        guard let raw = overrideDict()[gameKey] else { return nil }
        if let mapped = legacySpeedNames[raw] { return mapped }
        return movetimeDefaults[raw] == nil ? nil : raw
    }

    /// Set or clear (nil) a game's speed override.
    static func setSpeedOverride(_ name: String?, gameKey: String) {
        var dict = overrideDict()
        if let name, movetimeDefaults[name] != nil {
            dict[gameKey] = name
        } else {
            dict.removeValue(forKey: gameKey)
        }
        UserDefaults.standard.set(dict, forKey: overridesKey)
    }

    /// The speed a game should be analyzed at: its override, else the
    /// global setting.
    static func resolvedSpeedName(gameKey: String) -> String {
        speedOverride(gameKey: gameKey) ?? speedName
    }

    static func movetimeMs(gameKey: String) -> UInt64 {
        movetimeDefaults[resolvedSpeedName(gameKey: gameKey)] ?? movetimeDefaults[defaultSpeedName]!
    }

    /// Pause for "find the better move" practice after these classifications.
    static var trainingEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "trainingEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "trainingEnabled") }
    }

    /// Whether inaccuracies also trigger the training pause (default: only
    /// mistakes and blunders).
    static var trainingIncludesInaccuracies: Bool {
        get { UserDefaults.standard.bool(forKey: "trainingIncludesInaccuracies") }
        set { UserDefaults.standard.set(newValue, forKey: "trainingIncludesInaccuracies") }
    }

    /// Whether the training pause also covers the opponent's bad moves
    /// (default: off — only the profile player's own moves are practiced).
    static var trainingIncludesOpponentMoves: Bool {
        get { UserDefaults.standard.bool(forKey: "trainingIncludesOpponentMoves") }
        set { UserDefaults.standard.set(newValue, forKey: "trainingIncludesOpponentMoves") }
    }
}

extension GameAnalysis {
    /// The per-position movetime this analysis ran at, parsed from the
    /// engine's `engineInfo` stamp ("<version>+sf19/<ms>ms").
    var analysisMovetimeMs: UInt64? {
        guard let slash = engineInfo.lastIndex(of: "/") else { return nil }
        let tail = engineInfo[engineInfo.index(after: slash)...]
        guard tail.hasSuffix("ms"), let value = UInt64(tail.dropLast(2)) else { return nil }
        return value
    }

    /// True when the analysis ran at a different speed than the game's
    /// desired speed (its per-game override, else the global setting).
    func isStaleForSpeed(_ movetimeMs: UInt64) -> Bool {
        analysisMovetimeMs != movetimeMs
    }

    /// The linked engine library's build stamp ("<version>+<engine pin>").
    static let currentBuildStamp = engineBuildStamp()

    /// True when the analysis was produced by a different engine build — e.g.
    /// after explanation wording changed — so it should be recomputed.
    var isStaleForBuild: Bool {
        guard let slash = engineInfo.firstIndex(of: "/") else { return true }
        return engineInfo[engineInfo.startIndex..<slash] != Substring(Self.currentBuildStamp)
    }

    /// True when the stored analysis must not be shown: its speed no
    /// longer matches the game's desired speed, or a different engine build
    /// produced it. Age never invalidates an analysis (the one-week expiry
    /// was removed on request): results stay valid until something about
    /// how they were produced changes.
    func needsRefresh(desiredSpeedMs: UInt64) -> Bool {
        isStaleForSpeed(desiredSpeedMs) || isStaleForBuild
    }
}

/// Outcome of fetching one chess.com archive during Download All.
private struct MonthFetch {
    let count: Int
    let error: Error?
}

/// Smooths the Download All rate: 100ms of pause per 10 games fetched,
/// shared across the concurrent archive fetches so the overall pacing
/// tracks the game count no matter how many months are in flight.
private actor DownloadPacer {
    private var gamesSincePause = 0

    func pace(games: Int) async throws {
        gamesSincePause += games
        let pauses = gamesSincePause / 10
        guard pauses > 0 else { return }
        gamesSincePause -= pauses * 10
        try await Task.sleep(nanoseconds: UInt64(pauses) * 100_000_000)
    }
}

@MainActor
final class AppModel: ObservableObject {
    /// Injectable for tests (fake services + a temporary store); the app
    /// uses the defaults everywhere.
    init(
        store: Store = Store(),
        lichess: any LichessFetching = LichessService(),
        chesscom: any ChessComFetching = ChessComService()
    ) {
        self.store = store
        self.lichess = lichess
        self.chesscom = chesscom
        // Point the engine's persistent position cache at app storage: game
        // analyses share opening positions heavily, and reused positions
        // skip the search until they expire a week after their last use.
        if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            configurePositionCache(directory: support.appendingPathComponent("ChessAnalyzer").path)
        }
        // Free non-visible accounts' games when iOS reports memory pressure
        // (see `evictGamesUnderPressure`). The token is cancelled in
        // deinit so test-created models don't accumulate observers.
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evictGamesUnderPressure(keeping: self?.lastEnsuredProfileId)
            }
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    /// False while the launch-time decode of saved accounts' game files
    /// is still running; the app root shows the loading screen until this
    /// flips true, so opening an account never lands on an empty game list
    /// that fills in later. With no accounts `load()` finishes almost
    /// immediately, so the screen is at most a single frame.
    @Published private(set) var startupComplete = false

    @Published var profiles: [PlayerProfile] = []
    /// profile.id -> games, newest first.
    @Published var games: [String: [GameRecord]] = [:]
    /// Profiles whose games are loaded in `games` (and therefore safe to
    /// merge into). A profile absent from this set has not been read yet —
    /// its page has not opened, or its read is still running — and merging
    /// a fresh batch into an empty in-memory list would clobber the real
    /// games. Views use `areGamesLoaded(_:)` to show a loading state until
    /// `ensureGamesLoaded(for:)` finishes.
    private(set) var loadedGameProfiles: Set<String> = []

    /// Whether a profile's games are in memory (its account page has been
    /// opened and the read finished, or it was added fresh).
    func areGamesLoaded(_ profile: PlayerProfile) -> Bool {
        loadedGameProfiles.contains(profile.id)
    }
    @Published var syncStates: [String: SyncState] = [:] {
        didSet { updateIdleTimer() }
    }
    /// "platform/user/gameId" -> analysis state.
    @Published var analysisStates: [String: AnalysisState] = [:] {
        didSet { updateIdleTimer() }
    }

    /// Keep the screen awake while downloads or analyses are running, so a
    /// long "Download All" or game analysis isn't killed by auto-lock. Every
    /// busy state funnels through syncStates/analysisStates, so watching the
    /// two dictionaries is enough — the timer is disabled while any entry is
    /// busy and re-enabled as soon as the last one finishes.
    private func updateIdleTimer() {
        let syncing = syncStates.values.contains { state in
            if case .syncing = state { return true }
            if case .downloading = state { return true }
            if case .analyzing = state { return true }
            return false
        }
        let analyzing = analysisStates.values.contains { state in
            if case .running = state { return true }
            return false
        }
        let busy = syncing || analyzing
        if UIApplication.shared.isIdleTimerDisabled != busy {
            UIApplication.shared.isIdleTimerDisabled = busy
        }
    }

    let store: Store
    private let lichess: any LichessFetching
    private let chesscom: any ChessComFetching
    private var downloadTasks: [String: Task<Void, Never>] = [:]
    private var lastForegroundSync = Date.distantPast

    static let syncThrottle: TimeInterval = 300

    // MARK: - Keys

    static func analysisKey(_ game: GameRecord) -> String {
        "\(game.platform.rawValue)/\(game.id)"
    }

    // MARK: - Profiles

    private let loadStarted = DispatchTime.now().uptimeNanoseconds

    func load() async {
        // Whatever happens, the loading screen must end — no accounts or a
        // failed profile read still show the list.
        defer {
            startupComplete = true
            let secs = Double(DispatchTime.now().uptimeNanoseconds - loadStarted) / 1_000_000_000
            StartupLog.note("launch load(): \(profiles.count) accounts in \(String(format: "%.2f", secs))s (games load lazily)")
        }
        // UI tests reset and seed the store on every launch (no-op in
        // production — the env var is never set outside the test hook).
        await store.seedUITestDataIfNeeded()
        profiles = await store.loadProfiles()
        // Games are NOT read at startup: an archive-sized library decoded
        // eagerly cost ~30s of loading screen and hundreds of MB resident
        // (every account's games in memory at once). Each account's games
        // load the first time its page opens (`ensureGamesLoaded`); the
        // home screen only needs the profile index.
        await restoreResumeRoute()
    }

    /// In-flight per-account game loads, so two screens opening the same
    /// account share one read.
    private var gamesLoadTasks: [String: Task<[GameRecord], Never>] = [:]

    private var memoryWarningObserver: NSObjectProtocol?

    /// The profile whose games were loaded most recently — the one the
    /// user is looking at, and the one memory-pressure eviction keeps.
    private var lastEnsuredProfileId: String?

    /// Drop every in-memory account's games except the visible one when iOS
    /// reports memory pressure. Games are the app's only large resident
    /// structure (an archive-sized library is tens of thousands of records),
    /// and eviction is cheap: `ensureGamesLoaded` re-reads an account from
    /// the store the next time its page opens.
    func evictGamesUnderPressure(keeping keepId: String?) {
        for profileId in games.keys where profileId != keepId {
            games[profileId] = nil
            loadedGameProfiles.remove(profileId)
        }
    }

    /// Load one account's games into `games` if they are not there yet.
    /// Idempotent and safe to call from anywhere; concurrent callers share
    /// a single read. Views gate on `areGamesLoaded(_:)` until it finishes.
    func ensureGamesLoaded(for profile: PlayerProfile) async {
        guard !areGamesLoaded(profile) else { return }
        let task = gamesLoadTasks[profile.id] ?? Task { [store] in
            await store.loadGames(platform: profile.platform, username: profile.username)
        }
        gamesLoadTasks[profile.id] = task
        let loaded = await task.value
        gamesLoadTasks[profile.id] = nil
        // The profile may have been removed while its games loaded; don't
        // resurrect the in-memory entry.
        guard profiles.contains(where: { $0.id == profile.id }) else { return }
        // Mark loaded before publishing: views re-render on the `games`
        // change and must already see the profile as loaded (never flashing
        // the empty state).
        loadedGameProfiles.insert(profile.id)
        games[profile.id] = loaded
        lastEnsuredProfileId = profile.id
    }

    // MARK: Resume navigation

    /// The game-browsing navigation path. Its last step is persisted so the
    /// app can return to the game review after iOS has terminated it in the
    /// background.
    @Published var gamePath: [GameRoute] = [] {
        didSet { persistResumeRoute() }
    }

    private func persistResumeRoute() {
        if case .review(let profileId, let gameId)? = gamePath.last {
            UserDefaults.standard.set([profileId, gameId], forKey: "resumeReview")
        } else {
            UserDefaults.standard.removeObject(forKey: "resumeReview")
        }
    }

    /// Re-enter the review the user was last in, when the account and the
    /// game still exist; otherwise forget the saved position. Games load
    /// lazily, so the resumed account's library is read here — the only
    /// startup-window exception to on-demand loading.
    func restoreResumeRoute() async {
        guard gamePath.isEmpty,
              let saved = UserDefaults.standard.stringArray(forKey: "resumeReview"),
              saved.count == 2 else { return }
        let (profileId, gameId) = (saved[0], saved[1])
        guard let profile = profiles.first(where: { $0.id == profileId }) else {
            UserDefaults.standard.removeObject(forKey: "resumeReview")
            return
        }
        await ensureGamesLoaded(for: profile)
        let gameExists = games[profileId]?.contains { $0.id == gameId } ?? false
        guard gameExists else {
            UserDefaults.standard.removeObject(forKey: "resumeReview")
            return
        }
        gamePath = [.games(profileId), .review(profileId, gameId)]
    }

    /// Validate a username against its platform and add the profile. Throws
    /// with a user-friendly message when the account does not exist.
    func addProfile(platform: Platform, username: String) async throws {
        let trimmed = username.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { throw NSError(domain: "ChessAnalyzer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Enter a username."]) }
        guard !profiles.contains(where: { $0.platform == platform && $0.username.lowercased() == trimmed.lowercased() }) else {
            throw NSError(domain: "ChessAnalyzer", code: 3, userInfo: [NSLocalizedDescriptionKey: "That account is already added."])
        }

        // Validate against the platform and build the profile.
        let profile: PlayerProfile
        switch platform {
        case .lichess:
            guard let info = try await lichess.profile(username: trimmed) else {
                throw NSError(domain: "ChessAnalyzer", code: 4, userInfo: [NSLocalizedDescriptionKey: LichessService.ServiceError.notFound(trimmed).errorDescription ?? "Not found."])
            }
            profile = PlayerProfile(platform: platform, username: trimmed, displayName: info.name,
                                     syncCursor: Self.dayString(info.createdAt), joinedAt: info.createdAt)
        case .chesscom:
            guard let info = try await chesscom.profile(username: trimmed) else {
                throw NSError(domain: "ChessAnalyzer", code: 5, userInfo: [NSLocalizedDescriptionKey: ChessComService.ServiceError.notFound(trimmed).errorDescription ?? "Not found."])
            }
            profile = PlayerProfile(platform: platform, username: trimmed, displayName: info.name,
                                    syncCursor: Self.dayString(info.joinedAt), joinedAt: info.joinedAt)
        case .imported:
            // Only the PGN import flow creates imported profiles.
            throw NSError(domain: "ChessAnalyzer", code: 6,
                          userInfo: [NSLocalizedDescriptionKey: "Imported games have no account."])
        case .play:
            // Played games are not accounts; the play screen builds them.
            throw NSError(domain: "ChessAnalyzer", code: 6,
                          userInfo: [NSLocalizedDescriptionKey: "Played games have no account."])
        }
        profiles.append(profile)
        // A new profile's store is empty; mark it loaded so download
        // batches publish into the (empty) list as they arrive.
        games[profile.id] = []
        loadedGameProfiles.insert(profile.id)

        try await store.saveProfiles(profiles)
        // The whole archive downloads in the background right away; no
        // separate "Download all" step exists anymore.
        downloadAll(profile)
    }

    // MARK: Scout session

    /// The scouted opponent's fetched games, kept in memory for the scout
    /// screen's drill-downs (family game lists and reviews). Replaced on
    /// every scout; never persisted.
    struct ScoutSession {
        var platform: Platform
        var username: String
        var games: [GameRecord]
    }

    @Published var scoutSession: ScoutSession?

    /// A throwaway profile for scout drill-downs: the review and game-list
    /// views are profile-driven, and the scouted handle IS the perspective
    /// they need. Analyses land under the same platform/username directory
    /// a real account with that handle would use, so they stay consistent
    /// if the account is ever added.
    func scoutProfile() -> PlayerProfile? {
        guard let session = scoutSession else { return nil }
        return PlayerProfile(
            platform: session.platform, username: session.username,
            displayName: session.username, addedAt: Date(),
            gameCount: session.games.count)
    }

    // MARK: PGN import

    /// The synthetic profile imported games live under (created on first
    /// import). Its id is stable, so re-imports merge into the same place.
    static var importedProfileID: String { "imported:imported" }

    /// Import PGN files picked from Files into the synthetic "Imported
    /// games" profile. Ids are content-hashed, so importing the same file
    /// again replaces rather than duplicates. Returns the number of games
    /// imported.
    @discardableResult
    func importPGNFiles(_ urls: [URL]) async throws -> Int {
        var imported = 0
        for url in urls {
            // Security-scoped access for Files-provider URLs.
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let text = try String(contentsOf: url, encoding: .utf8)
            let name = url.deletingPathExtension().lastPathComponent
            let records = PGNFileImport.records(fromText: text, sourceName: name)
            guard !records.isEmpty else { continue }
            try await store.saveGames(platform: .imported, username: "imported", records)
            imported += records.count
        }
        guard imported > 0 else { return 0 }

        // The synthetic profile appears on first import.
        if !profiles.contains(where: { $0.id == Self.importedProfileID }) {
            profiles.append(PlayerProfile(
                platform: .imported, username: "imported",
                displayName: "Imported games", addedAt: Date(), gameCount: 0))
            games[Self.importedProfileID] = []
            loadedGameProfiles.insert(Self.importedProfileID)
        }
        // Publish the merged library.
        let stored = await store.loadGames(platform: .imported, username: "imported")
        games[Self.importedProfileID] = stored
        if let index = profiles.firstIndex(where: { $0.id == Self.importedProfileID }) {
            var updated = profiles[index]
            updated.gameCount = stored.count
            profiles[index] = updated
        }
        try await store.saveProfiles(profiles)
        return imported
    }

    func removeProfile(_ profile: PlayerProfile) {
        downloadTasks[profile.id]?.cancel()
        downloadTasks[profile.id] = nil
        profiles.removeAll { $0.id == profile.id }
        games[profile.id] = nil
        loadedGameProfiles.remove(profile.id)
        syncStates[profile.id] = nil
        // Drop any analyze-all run or queue slot the profile held; a
        // cancelled running account frees the engine for the next waiter.
        if analyzeAllRunningId == profile.id {
            analyzeAllTasks[profile.id]?.cancel()
            analyzeAllRunningId = nil
            startNextAnalyzeAll()
        }
        analyzeAllTasks[profile.id] = nil
        analyzeAllRunTokens[profile.id] = nil
        queuedAnalyzeAllProfileIds.removeAll { $0 == profile.id }
        Self.setAnalyzeAllPending(profile.id, pending: false)
        Task {
            try? await store.deleteProfileData(platform: profile.platform, username: profile.username)
            try? await store.saveProfiles(profiles)
        }
    }

    // MARK: - Sync / download

    /// First fetch when a profile is added: the last 100 games.

    /// Incremental sync: only games finished since the last sync.
    func syncProfile(_ profile: PlayerProfile) async {
        // Imported games have no remote to sync.
        guard profile.platform != .imported else { return }
        guard syncStates[profile.id] == nil || syncStates[profile.id] == .idle || isSyncError(profile.id) else { return }
        syncStates[profile.id] = .syncing("Syncing…")
        do {
            let fetched: [GameRecord]
            switch profile.platform {
            case .lichess:
                let since = profile.lastSyncAt.map { $0.addingTimeInterval(-86_400) } // 1-day overlap
                fetched = try await lichess.fetchGames(username: profile.username, since: since, max: 100)
            case .chesscom:
                fetched = try await chesscom.fetchIncremental(username: profile.username, now: Date())
            case .imported, .play:
                // Guarded above; unreachable.
                fetched = []
            }
            try await ingest(profile, fetched)
            syncStates[profile.id] = .idle
        } catch {
            syncStates[profile.id] = .error(errorMessage(error))
        }
    }

    private func isSyncError(_ id: String) -> Bool {
        if case .error = syncStates[id] { return true }
        return false
    }

    /// Full download of every game, with progress. Cancels any running
    /// download for the same profile.
    func downloadAll(_ profile: PlayerProfile) {
        downloadTasks[profile.id]?.cancel()
        let task = Task { [weak self] in
            guard let self else { return }
            await self.runDownloadAll(profile)
        }
        downloadTasks[profile.id] = task
    }

    func cancelDownloadAll(_ profile: PlayerProfile) {
        downloadTasks[profile.id]?.cancel()
        downloadTasks[profile.id] = nil
        if syncStates[profile.id] != nil {
            syncStates[profile.id] = .idle
        }
    }

    private func runDownloadAll(_ profile: PlayerProfile) async {
        guard profile.platform != .imported else { return }
        syncStates[profile.id] = .downloading(fraction: 0, games: 0)
        do {
            var total = 0
            switch profile.platform {
            case .imported, .play:
                // Guarded above; unreachable.
                break
            case .lichess:
                // Page backwards with `since` until a page comes up empty.
                // (joinedAt, never syncCursor — syncing overwrites the cursor.)
                let createdAt = profile.joinedAt ?? Date(timeIntervalSince1970: 0)
                var cursor = Date()
                var emptyPages = 0
                var lastPageError: Error?
                while !Task.isCancelled, emptyPages < 2, cursor >= createdAt.addingTimeInterval(-86_400 * 30) {
                    let page: [GameRecord]
                    do {
                        page = try await lichess.fetchGames(username: profile.username, since: cursor, max: 100)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        // A failed page stops paging but keeps what we have;
                        // only a total failure surfaces as an error.
                        lastPageError = error
                        break
                    }
                    try await storeAndPublish(profile, page)
                    total += page.count
                    syncStates[profile.id] = .downloading(fraction: min(1, Double(total) / 2000), games: total)
                    if page.isEmpty {
                        emptyPages += 1
                    } else {
                        emptyPages = 0
                        if let oldest = page.compactMap(\.endTime).min() {
                            cursor = oldest.addingTimeInterval(-1)
                        } else {
                            break
                        }
                    }
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
                if total == 0, let lastPageError {
                    throw lastPageError
                }
            case .chesscom:
                let archives = try await chesscom.archiveURLs(username: profile.username)
                // Prune only archives predating account creation; nil (older
                // profiles) downloads the full history.
                let joined = profile.joinedAt
                let relevant = archives.filter { url in
                    guard let joined, let month = ChessComService.month(of: url) else { return true }
                    return month >= joined.addingTimeInterval(-86_400 * 62)
                }
                // A single bad month (the API occasionally 404s or 5xxes one)
                // must not abort a multi-minute walk; skip it and only fail
                // if nothing at all could be fetched.
                var lastMonthError: Error?
                var failedMonths = 0
                var completed = 0
                // Pacing: 100ms of pause per 10 games fetched, shared across
                // the concurrent fetches so the overall rate tracks the
                // game count regardless of how many months are in flight.
                let pacer = DownloadPacer()
                // Three archives at a time: an archive-sized account is
                // network-latency-bound, and a small window multiplies the
                // throughput without hammering the API. Each month still
                // stores and publishes as soon as it arrives, so the account
                // page fills in as the download proceeds.
                let chunkSize = 3
                var start = 0
                while start < relevant.count {
                    if Task.isCancelled { break }
                    let chunk = Array(relevant[start..<min(start + chunkSize, relevant.count)])
                    start += chunkSize
                    try await withThrowingTaskGroup(of: MonthFetch.self) { group in
                        for url in chunk {
                            group.addTask {
                                do {
                                    let games = try await self.chesscom.fetchArchive(url)
                                    try await self.storeAndPublish(profile, games)
                                    // Cancellable: cancelling during the pause
                                    // ends the download, like cancellation
                                    // anywhere else in the walk.
                                    try await pacer.pace(games: games.count)
                                    return MonthFetch(count: games.count, error: nil)
                                } catch is CancellationError {
                                    throw CancellationError()
                                } catch {
                                    return MonthFetch(count: 0, error: error)
                                }
                            }
                        }
                        for try await outcome in group {
                            total += outcome.count
                            completed += 1
                            if let error = outcome.error {
                                lastMonthError = error
                                failedMonths += 1
                            }
                            syncStates[profile.id] = .downloading(
                                fraction: Double(completed) / Double(max(relevant.count, 1)), games: total)
                        }
                    }
                }
                if total == 0, let lastMonthError {
                    throw lastMonthError
                }
                if failedMonths > 0 {
                    print("DownloadAll: skipped \(failedMonths) of \(relevant.count) chess.com archives")
                }
            }
            if Task.isCancelled {
                syncStates[profile.id] = .idle
                return
            }
            // Games were stored and published batch by batch; only the
            // profile's sync metadata remains.
            if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
                var updated = profiles[index]
                updated.lastSyncAt = Date()
                if loadedGameProfiles.contains(profile.id), let count = games[profile.id]?.count {
                    updated.gameCount = count
                }
                if let newest = games[profile.id]?.first?.endTime {
                    updated.syncCursor = Self.dayString(newest)
                }
                profiles[index] = updated
            }
            try await store.saveProfiles(profiles)
            syncStates[profile.id] = .idle
        } catch is CancellationError {
            syncStates[profile.id] = .idle
        } catch {
            syncStates[profile.id] = .error(errorMessage(error))
        }
        downloadTasks[profile.id] = nil
    }

    /// Write a batch of games to the store and, when the profile's games are
    /// already in memory, publish the merged list. Large downloads publish
    /// batch by batch so the account page fills in as games arrive, instead
    /// of one long write-and-publish at the end. A profile whose games are
    /// not in memory (startup load still reading it from disk) gets the write
    /// only — merging into an empty in-memory list would clobber the real
    /// games; the startup load picks the batch up when it finishes.
    @discardableResult
    private func storeAndPublish(_ profile: PlayerProfile, _ batch: [GameRecord]) async throws -> Int {
        try await store.saveGames(platform: profile.platform, username: profile.username, batch)
        guard loadedGameProfiles.contains(profile.id) else { return 0 }
        var merged = games[profile.id] ?? []
        if !batch.isEmpty {
            let batchIDs = Set(batch.map { $0.id })
            merged.removeAll { batchIDs.contains($0.id) }
            merged.append(contentsOf: batch)
            merged.sort { ($0.endTime ?? .distantPast) > ($1.endTime ?? .distantPast) }
        }
        games[profile.id] = merged
        return merged.count
    }

    /// Merge fetched games into storage and published state, then refresh the
    /// profile's sync metadata. Re-fetched ids replace their stored records
    /// (so fields added in newer app versions, like end reasons, backfill on
    /// re-download).
    private func ingest(_ profile: PlayerProfile, _ fetched: [GameRecord]) async throws {
        let publishedCount = try await storeAndPublish(profile, fetched)

        var updated = profile
        updated.lastSyncAt = Date()
        if loadedGameProfiles.contains(profile.id) {
            if publishedCount > 0 { updated.gameCount = publishedCount }
            if let newest = games[profile.id]?.first?.endTime {
                updated.syncCursor = Self.dayString(newest)
            }
        }
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = updated
        }
        try await store.saveProfiles(profiles)
    }

    /// Sync every profile when the app returns to the foreground (throttled).
    func syncOnForeground() async {
        guard Date().timeIntervalSince(lastForegroundSync) > Self.syncThrottle else { return }
        lastForegroundSync = Date()
        for profile in profiles {
            await syncProfile(profile)
        }
    }

    // MARK: - Analysis

    func analysisState(for game: GameRecord) -> AnalysisState {
        analysisStates[Self.analysisKey(game)] ?? .none
    }

    /// Live analyses in flight or recently finished: game key -> the latest
    /// record. During a run these grow move by move, so the open review can
    /// show each classification (and pause on blunders) the moment its move
    /// is evaluated, instead of waiting for the whole game.
    @Published var liveAnalyses: [String: GameAnalysis] = [:]

    /// Start (or re-start) analysis of a game. Runs off the main actor and
    /// publishes progress; the result is persisted. `force` re-runs even a
    /// completed analysis (used when the speed setting changed).
    func analyze(_ game: GameRecord, profile: PlayerProfile, force: Bool = false) {
        let key = Self.analysisKey(game)
        guard force || analysisStates[key] == nil || analysisStates[key] == AnalysisState.none || isAnalysisFailed(key) else { return }
        Task { await analyzeAndWait(game, profile: profile) }
    }

    /// The analysis speed this game should have: its per-game override,
    /// else the global setting.
    static func desiredSpeedMs(for game: GameRecord) -> UInt64 {
        AnalysisSettings.movetimeMs(gameKey: analysisKey(game))
    }

    /// One game's progressive analysis, awaited to completion. Shared by the
    /// per-game entry point and the analyze-everything queue. Cancellation
    /// (from the queue's cancel button, or view dismissal semantics) leaves
    /// the game marked not-analyzed: the position cache makes a restart
    /// cheap, and nothing partial is persisted.
    private func analyzeAndWait(_ game: GameRecord, profile: PlayerProfile) async {
        let key = Self.analysisKey(game)
        analysisStates[key] = .running(fraction: 0)

        // Per-game: the override wins over the global setting.
        let movetime = AnalysisSettings.movetimeMs(gameKey: key)
        let username = profile.username
        let totalMoves = game.pgnMoves.count
        do {
            // Progressive analysis: the game is analyzed move-prefix by
            // move-prefix. Each prefix reuses the engine's position cache
            // for everything already searched, so every step costs exactly
            // one new position search, and the review can display each
            // classification as soon as its move is evaluated. The loop's
            // final prefix IS the full game. Only that final record is
            // persisted; an interrupted run restarts cheaply because the
            // searched positions are cached.
            var latest: GameAnalysis? = nil
            for k in 1...max(totalMoves, 1) {
                if Task.isCancelled { throw CancellationError() }
                let prefix = Array(game.pgnMoves.prefix(k))
                let analysis = try await Task.detached(priority: .userInitiated, operation: {
                    try analyzeGame(
                        startFen: game.startFen,
                        movesSan: prefix,
                        movetimeMs: movetime,
                        // Position-level progress is moot: the loop
                        // publishes move-level progress itself.
                        listener: AnalysisListenerAdapter { _, _ in }
                    )
                }).value
                liveAnalyses[key] = analysis
                analysisStates[key] = .running(
                    fraction: Double(min(k, totalMoves)) / Double(max(totalMoves, 1)))
                latest = analysis
            }
            if let latest {
                try await store.saveAnalysis(
                    platform: game.platform, username: username, gameId: game.id, analysis: latest)
            }
            analysisStates[key] = .complete
            // Refresh any open review view.
            NotificationCenter.default.post(name: .analysisDidComplete, object: key)
        } catch is CancellationError {
            analysisStates[key] = nil
        } catch {
            analysisStates[key] = .failed(errorMessage(error))
        }
    }

    // MARK: - Analyze everything

    private var analyzeAllTasks: [String: Task<Void, Never>] = [:]

    /// Analyze-all runs for ONE account at a time: the engine (and the CPU)
    /// is shared, and parallel queues would only split the same work while
    /// making every run slower. Accounts started while another runs wait
    /// here, first-in-first-out; the view shows a queued state.
    @Published private(set) var queuedAnalyzeAllProfileIds: [String] = []
    private var analyzeAllRunningId: String?
    /// Identifies the current run per profile, so a cancelled task's late
    /// completion can't clear the slot a restart just claimed.
    private var analyzeAllRunTokens: [String: UUID] = [:]

    /// Profile ids whose analyze-all queue was interrupted — the app was
    /// killed or suspended mid-queue — so the next launch can offer to
    /// resume. iOS suspends (and sometimes kills) backgrounded apps, so the
    /// queue cannot run on a locked phone; the account page turns a stale
    /// flag into a one-tap resume. Set while a queue runs; cleared when it
    /// finishes or the user explicitly cancels (a decision, not an
    /// interruption).
    private static let pendingAnalyzeAllKey = "pendingAnalyzeAllProfileIds"

    static func pendingAnalyzeAllProfiles() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: pendingAnalyzeAllKey) ?? [])
    }

    static func setAnalyzeAllPending(_ profileId: String, pending: Bool) {
        var ids = Set(UserDefaults.standard.stringArray(forKey: pendingAnalyzeAllKey) ?? [])
        if pending { ids.insert(profileId) } else { ids.remove(profileId) }
        UserDefaults.standard.set(Array(ids), forKey: pendingAnalyzeAllKey)
    }

    /// Queue every game of the account for analysis, newest first, skipping
    /// games whose stored analysis is already fresh (same engine build and
    /// speed setting). Only one account analyzes at a time: starting a
    /// second while another runs queues it (FIFO) until the first finishes
    /// or is cancelled. Runs until it finishes or is cancelled.
    func analyzeAll(_ profile: PlayerProfile) {
        // Already running (or still winding down after a cancel)?
        if let task = analyzeAllTasks[profile.id], !task.isCancelled { return }
        guard analyzeAllRunningId != profile.id,
              !queuedAnalyzeAllProfileIds.contains(profile.id) else { return }
        Self.setAnalyzeAllPending(profile.id, pending: true)
        if analyzeAllRunningId != nil {
            queuedAnalyzeAllProfileIds.append(profile.id)
            return
        }
        beginAnalyzeAllRun(profile)
    }

    private func beginAnalyzeAllRun(_ profile: PlayerProfile) {
        analyzeAllRunningId = profile.id
        let token = UUID()
        analyzeAllRunTokens[profile.id] = token
        analyzeAllTasks[profile.id] = Task { [weak self] in
            guard let self else { return }
            await self.runAnalyzeAll(profile)
            // A cancel followed by a restart may have claimed the slot with
            // a newer run; a stale completion must not clear it.
            guard self.analyzeAllRunTokens[profile.id] == token else { return }
            self.analyzeAllTasks[profile.id] = nil
            self.analyzeAllRunTokens[profile.id] = nil
            if self.analyzeAllRunningId == profile.id {
                self.analyzeAllRunningId = nil
            }
            self.startNextAnalyzeAll()
        }
    }

    /// Dequeue the next waiting account when the engine is free.
    private func startNextAnalyzeAll() {
        guard analyzeAllRunningId == nil else { return }
        while !queuedAnalyzeAllProfileIds.isEmpty {
            let id = queuedAnalyzeAllProfileIds.removeFirst()
            guard let profile = profiles.first(where: { $0.id == id }) else { continue }
            beginAnalyzeAllRun(profile)
            return
        }
    }

    func cancelAnalyzeAll(_ profile: PlayerProfile) {
        analyzeAllTasks[profile.id]?.cancel()
        analyzeAllTasks[profile.id] = nil
        analyzeAllRunTokens[profile.id] = nil
        Self.setAnalyzeAllPending(profile.id, pending: false)
        if case .analyzing = syncStates[profile.id] {
            syncStates[profile.id] = .idle
        }
        if analyzeAllRunningId == profile.id {
            analyzeAllRunningId = nil
            // The freed engine goes to the next waiting account.
            startNextAnalyzeAll()
        } else {
            queuedAnalyzeAllProfileIds.removeAll { $0 == profile.id }
        }
    }

    /// What the analyze-everything queue has to do right now: games with
    /// no stored analysis (stale ones re-run but are not counted — reading
    /// each analysis to check staleness is the expensive thing this avoids)
    /// and the engine-seconds those games represent at their desired
    /// speeds (per-game override wins, else the global setting). The queue
    /// itself walks the list newest-first.
    func analyzeAllEstimate(_ profile: PlayerProfile) async -> (queued: Int, engineMs: Int, total: Int) {
        let games = self.games[profile.id] ?? []
        let analyzed = Set(await store.analyzedGameIds(
            platform: profile.platform, username: profile.username))
        let overrides = AnalysisSettings.overridesSnapshot()
        let globalMs = Int(AnalysisSettings.movetimeMs)
        var queued = 0
        var engineMs = 0
        for game in games {
            guard !analyzed.contains(game.id) else { continue }
            queued += 1
            let name = overrides[Self.analysisKey(game)] ?? AnalysisSettings.speedName
            engineMs += game.pgnMoves.count * Int(AnalysisSettings.movetimeDefaults[name] ?? UInt64(globalMs))
        }
        return (queued, engineMs, games.count)
    }

    private func runAnalyzeAll(_ profile: PlayerProfile) async {
        let games = self.games[profile.id] ?? []
        guard !games.isEmpty else { return }
        syncStates[profile.id] = .analyzing(done: 0, total: games.count)
        var done = 0
        for game in games {
            if Task.isCancelled { break }
            // Skip games whose stored analysis is current; the freshness
            // rules are the same ones the review applies.
            if let existing = await store.loadAnalysis(
                platform: game.platform, username: profile.username, gameId: game.id),
                !existing.needsRefresh(desiredSpeedMs: Self.desiredSpeedMs(for: game)) {
                // A cancel may have landed during the analysis read; a
                // cancelled run must not repaint its progress afterwards.
                if Task.isCancelled { break }
                done += 1
                syncStates[profile.id] = .analyzing(done: done, total: games.count)
                continue
            }
            await analyzeAndWait(game, profile: profile)
            if Task.isCancelled { break }
            done += 1
            syncStates[profile.id] = .analyzing(done: done, total: games.count)
        }
        if !Task.isCancelled {
            syncStates[profile.id] = .idle
            Self.setAnalyzeAllPending(profile.id, pending: false)
        }
    }

    /// Async load of a stored analysis (used by the review view).
    func fetchAnalysis(_ game: GameRecord, profile: PlayerProfile) async -> GameAnalysis? {
        await store.loadAnalysis(platform: game.platform, username: profile.username, gameId: game.id)
    }

    // MARK: - Puzzles from the player's own games

    @Published var puzzleBank: [PuzzleRecord] = []

    func loadPuzzleBank() async {
        puzzleBank = await store.loadPuzzles()
    }

    /// Rebuild the puzzle bank for an account: every stored mistake or
    /// blunder the player made in an analyzed game, newest first. Solve
    /// history (counts, last-solved) survives rebuilds by puzzle id.
    func rebuildPuzzleBank(for profile: PlayerProfile) async {
        let games = self.games[profile.id] ?? []
        // One query for the account's analyses, keyed by game id.
        let analyses = await store.loadAnalyses(platform: profile.platform, username: profile.username)
        guard !analyses.isEmpty, !games.isEmpty else {
            puzzleBank = puzzleBank.filter { $0.profileId != profile.id }
            return
        }

        // Candidate plies, newest games first.
        var candidates: [(game: GameRecord, ply: Int, assessment: MoveAssessment)] = []
        for game in games {
            guard let analysis = analyses[game.id] else { continue }
            guard let playerColor = game.color(of: profile.username) else { continue }
            for assessment in analysis.plies {
                guard assessment.color.lowercased() == playerColor,
                      assessment.classification == .mistake || assessment.classification == .blunder,
                      let bestUci = assessment.bestUci, !bestUci.isEmpty,
                      Int(assessment.ply) >= 1, Int(assessment.ply) <= game.pgnMoves.count else { continue }
                candidates.append((game, Int(assessment.ply), assessment))
            }
        }

        // FENs come from replaying each source game once.
        var pliesByGame: [String: [(ply: Int, assessment: MoveAssessment)]] = [:]
        for candidate in candidates {
            pliesByGame[candidate.game.id, default: []].append((candidate.ply, candidate.assessment))
        }
        var existing = puzzleBank.filter { $0.profileId != profile.id }
        let history = Dictionary(uniqueKeysWithValues: puzzleBank.map { ($0.id, $0) })
        for (gameId, plies) in pliesByGame {
            guard let game = games.first(where: { $0.id == gameId }) else { continue }
            let replay = await Task.detached(priority: .userInitiated) {
                replayGame(startFen: game.startFen, movesSan: game.pgnMoves)
            }.value
            guard replay.errorMessage == nil, let playerColor = game.color(of: profile.username) else { continue }
            for (ply, assessment) in plies {
                guard ply - 1 < replay.fens.count,
                      let bestUci = assessment.bestUci,
                      let bestSan = assessment.bestSan else { continue }
                let id = "\(profile.id)/\(gameId)#\(ply)"
                var puzzle = history[id] ?? PuzzleRecord(
                    id: id, profileId: profile.id, gameId: gameId,
                    fen: replay.fens[ply - 1], color: playerColor,
                    bestUci: bestUci, bestSan: bestSan,
                    playedSan: assessment.san,
                    classification: assessment.classification == .blunder ? "blunder" : "mistake",
                    opponent: GameResults.opponentName(game, username: profile.username),
                    addedAt: game.endTime ?? Date())
                puzzle.fen = replay.fens[ply - 1]
                puzzle.bestUci = bestUci
                puzzle.bestSan = bestSan
                // Backfill the explanation too, so records stored before it
                // existed pick it up on the next rebuild.
                puzzle.explanation = assessment.explanation
                // The opponent's move that led to the puzzle position, for
                // the reveal animation (the bad move is at 1-based `ply`,
                // so its predecessor is the 0-based index ply-2).
                if ply >= 2, ply - 2 < replay.moves.count, ply - 2 < replay.fens.count {
                    puzzle.setupFen = replay.fens[ply - 2]
                    puzzle.lastMove = replay.moves[ply - 2]
                }
                existing.append(puzzle)
            }
        }
        puzzleBank = existing
        try? await store.savePuzzles(existing)
    }

    /// Record a solve for a puzzle and persist the bank.
    func markPuzzleSolved(_ puzzle: PuzzleRecord) {
        guard let index = puzzleBank.firstIndex(where: { $0.id == puzzle.id }) else { return }
        puzzleBank[index].solvedCount += 1
        puzzleBank[index].lastSolvedAt = Date()
        let snapshot = puzzleBank
        let store = self.store
        Task.detached { try? await store.savePuzzles(snapshot) }
    }

    // MARK: - Backup

    /// Write the whole library to one JSON file in the app's Documents
    /// folder, which the Files app shows as the app's own folder (the app
    /// sets UIFileSharingEnabled for exactly this). The temp directory is
    /// not an option: iOS purges it at will, and a backup the user cannot
    /// find is no backup at all.
    /// `progress` receives (games decoded, total games) during the export.
    func makeBackupFile(progress: ((Int, Int) -> Void)? = nil) async throws -> URL {
        let documents = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask).first!
        let url = documents.appendingPathComponent("ChessReviewer-Backup.json")
        try? FileManager.default.removeItem(at: url)
        try await store.exportBackup(to: url, progress: progress)
        return url
    }

    /// Import a backup file and reload everything. Returns the number of
    /// games merged in.
    func importBackup(from archive: URL) async throws -> Int {
        let imported = try await store.importBackup(from: archive)
        await load()
        return imported
    }

    private func isAnalysisFailed(_ key: String) -> Bool {
        if case .failed = analysisStates[key] { return true }
        return false
    }

    // MARK: - Helpers

    private func errorMessage(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    static func dayString(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: date)
    }

    static func date(fromDayString string: String) -> Date? {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "UTC")
        return f.date(from: string)
    }
}

extension Notification.Name {
    static let analysisDidComplete = Notification.Name("ChessAnalyzer.analysisDidComplete")
}