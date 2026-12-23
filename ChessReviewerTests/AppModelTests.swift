import XCTest
@testable import ChessReviewer

/// In-memory fakes for the platform services: the orchestration under test
/// (AppModel) never sees a network. Call-recording is lock-protected because
/// downloads call the services from detached tasks.
final class FakeLichessService: @unchecked Sendable, LichessFetching {
    var profileResult: (name: String, createdAt: Date)?
    var profileThrows = false
    /// Pages served by fetchGames in order; once exhausted, every further
    /// call returns an empty page (the app stops after two empty pages).
    var pages: [[GameRecord]] = []
    var fetchThrows = false

    private let lock = NSLock()
    private var _profileCalls: [String] = []
    private var _fetchCalls: [(since: Date?, max: Int)] = []
    private var _pageRequests = 0

    var profileCalls: [String] {
        lock.lock(); defer { lock.unlock() }
        return _profileCalls
    }
    var fetchCalls: [(since: Date?, max: Int)] {
        lock.lock(); defer { lock.unlock() }
        return _fetchCalls
    }

    func profile(username: String) async throws -> (name: String, createdAt: Date)? {
        lock.lock(); _profileCalls.append(username); lock.unlock()
        if profileThrows { throw NSError(domain: "fake", code: 1) }
        return profileResult
    }

    func fetchGames(username: String, since: Date?, max: Int) async throws -> [GameRecord] {
        lock.lock()
        _fetchCalls.append((since, max))
        let index = _pageRequests
        _pageRequests += 1
        lock.unlock()
        if fetchThrows { throw NSError(domain: "fake", code: 2) }
        guard index < pages.count else { return [] }
        return pages[index]
    }
}

final class FakeChessComService: @unchecked Sendable, ChessComFetching {
    var profileResult: (name: String, joinedAt: Date)?
    var archives: [URL] = []
    /// url absolute string -> games for that month.
    var monthGames: [String: [GameRecord]] = [:]
    var incrementalGames: [GameRecord] = []
    var throwsOnArchive = false

    private let lock = NSLock()
    private var _profileCalls: [String] = []
    private var _archiveFetches: [String] = []

    var profileCalls: [String] {
        lock.lock(); defer { lock.unlock() }
        return _profileCalls
    }
    var archiveFetches: [String] {
        lock.lock(); defer { lock.unlock() }
        return _archiveFetches
    }

    func profile(username: String) async throws -> (name: String, joinedAt: Date)? {
        lock.lock(); _profileCalls.append(username); lock.unlock()
        return profileResult
    }

    func archiveURLs(username: String) async throws -> [URL] { archives }

    func fetchArchive(_ url: URL) async throws -> [GameRecord] {
        lock.lock(); _archiveFetches.append(url.absoluteString); lock.unlock()
        if throwsOnArchive { throw NSError(domain: "fake", code: 3) }
        return monthGames[url.absoluteString] ?? []
    }

    func fetchIncremental(username: String, now: Date) async throws -> [GameRecord] {
        incrementalGames
    }
}

/// AppModel orchestration against fakes and a temporary store: profile
/// add/validation, download-all paging and archive walking, incremental
/// sync, error surfacing, profile removal, and the analyze-everything
/// queue (real engine, Quick speed).
@MainActor
final class AppModelTests: XCTestCase {
    private var tempDir: URL!
    private var store: Store!
    private var lichess: FakeLichessService!
    private var chesscom: FakeChessComService!
    private var model: AppModel!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("appmodel-tests-\(UUID().uuidString)", isDirectory: true)
        store = Store(baseURL: tempDir)
        lichess = FakeLichessService()
        chesscom = FakeChessComService()
        model = AppModel(store: store, lichess: lichess, chesscom: chesscom)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        model = nil
        store = nil
        lichess = nil
        chesscom = nil
        tempDir = nil
        super.tearDown()
    }

    // MARK: Helpers

    private func game(_ id: String, platform: Platform = .lichess,
                      white: String = "alice", black: String = "bob",
                      endTime: Date) -> GameRecord {
        GameRecord(id: id, platform: platform, white: white, black: black,
                   result: .whiteWin, endTime: endTime, pgnMoves: ["e4", "e5"],
                   endReason: "resigned")
    }

    /// Poll a condition on the main actor without blocking it.
    private func waitUntil(_ timeout: TimeInterval = 15,
                           _ condition: @escaping () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        return condition()
    }

    private func profileWith(_ id: String) -> PlayerProfile? {
        model.profiles.first { $0.id == id }
    }

    // MARK: Add profile + download all

    func testAddProfileLichessPagesThroughHistory() async throws {
        lichess.profileResult = ("Test User", Date(timeIntervalSince1970: 1_500_000_000))
        let day: Double = 86_400
        lichess.pages = [
            [game("a", endTime: Date(timeIntervalSince1970: 1_700_000_000)),
             game("b", endTime: Date(timeIntervalSince1970: 1_700_000_000 - day))],
            [game("c", endTime: Date(timeIntervalSince1970: 1_700_000_000 - 2 * day)),
             game("d", endTime: Date(timeIntervalSince1970: 1_700_000_000 - 3 * day))],
        ]

        try await model.addProfile(platform: .lichess, username: "alice")
        let id = "lichess:alice"
        // addProfile kicks off the background download; wait for it to settle.
        let settled = await waitUntil {
            if let state = self.model.syncStates[id], case .idle = state { return true }
            if case .error = self.model.syncStates[id] { return true }
            return false
        }
        XCTAssertTrue(settled, "the download should finish")

        XCTAssertEqual(lichess.profileCalls, ["alice"])
        guard case .idle? = self.model.syncStates[id] else {
            return XCTFail("download should end idle, got \(String(describing: self.model.syncStates[id]))")
        }
        // Newest-first in memory, all four games stored.
        XCTAssertEqual(self.model.games[id]?.map(\.id), ["a", "b", "c", "d"])
        let stored = await store.loadGames(platform: .lichess, username: "alice")
        XCTAssertEqual(Set(stored.map(\.id)), ["a", "b", "c", "d"])
        XCTAssertEqual(profileWith(id)?.gameCount, 4)
        // Paging walked past the last page until two empty ones ended it.
        XCTAssertGreaterThanOrEqual(lichess.fetchCalls.count, 4)
        // The first page asks "since now"; later pages step back in time.
        XCTAssertNotNil(lichess.fetchCalls.first?.since)
    }

    func testAddProfileChessComWalksArchives() async throws {
        chesscom.profileResult = ("Magnus", Date(timeIntervalSince1970: 1_000_000_000))
        let may = URL(string: "https://api.chess.com/pub/player/magnus/games/2024/05")!
        let june = URL(string: "https://api.chess.com/pub/player/magnus/games/2024/06")!
        chesscom.archives = [may, june]
        chesscom.monthGames = [
            may.absoluteString: [game("m1", platform: .chesscom,
                                      endTime: Date(timeIntervalSince1970: 1_700_000_000))],
            june.absoluteString: [game("m2", platform: .chesscom,
                                       endTime: Date(timeIntervalSince1970: 1_700_100_000))],
        ]

        try await model.addProfile(platform: .chesscom, username: "magnus")
        let id = "chesscom:magnus"
        let settled = await waitUntil {
            if let state = self.model.syncStates[id], case .idle = state { return true }
            if case .error = self.model.syncStates[id] { return true }
            return false
        }
        XCTAssertTrue(settled)
        guard case .idle? = self.model.syncStates[id] else {
            return XCTFail("download should end idle, got \(String(describing: self.model.syncStates[id]))")
        }
        XCTAssertEqual(Set(chesscom.archiveFetches), Set([may.absoluteString, june.absoluteString]))
        XCTAssertEqual(self.model.games[id]?.map(\.id), ["m2", "m1"], "newest first")
        let stored = await store.loadGames(platform: .chesscom, username: "magnus")
        XCTAssertEqual(Set(stored.map(\.id)), ["m1", "m2"])
    }

    func testAddProfileValidation() async {
        // Unknown account.
        lichess.profileResult = nil
        do {
            try await model.addProfile(platform: .lichess, username: "nobody")
            XCTFail("a missing account must throw")
        } catch { /* expected */ }

        // Empty username.
        do {
            try await model.addProfile(platform: .lichess, username: "   ")
            XCTFail("an empty username must throw")
        } catch { /* expected */ }

        // Duplicate.
        lichess.profileResult = ("Test", Date())
        try? await model.addProfile(platform: .lichess, username: "alice")
        // Wait for the background download to settle before re-adding.
        _ = await waitUntil {
            if case .idle? = self.model.syncStates["lichess:alice"] { return true }
            return self.model.syncStates["lichess:alice"] == nil
        }
        do {
            try await model.addProfile(platform: .lichess, username: "ALICE")
            XCTFail("a duplicate account must throw (case-insensitive)")
        } catch { /* expected */ }
    }

    // MARK: Sync

    func testSyncProfileIngestsNewGames() async throws {
        // Pre-existing library on disk.
        try await store.saveProfiles([
            PlayerProfile(platform: .lichess, username: "alice", displayName: "Alice",
                          addedAt: Date(), lastSyncAt: Date(timeIntervalSince1970: 1_699_000_000),
                          gameCount: 1,
                          joinedAt: Date(timeIntervalSince1970: 1_500_000_000)),
        ])
        try await store.saveGames(platform: .lichess, username: "alice", [
            game("old", endTime: Date(timeIntervalSince1970: 1_699_000_000)),
        ])
        await model.load()

        lichess.pages = [[game("fresh", endTime: Date())]]
        let profile = try XCTUnwrap(model.profiles.first)
        // Games load lazily now; the sync test needs the library in memory
        // to verify the merge (an account page opening is what normally
        // triggers this).
        await model.ensureGamesLoaded(for: profile)
        await model.syncProfile(profile)

        guard case .idle? = self.model.syncStates[profile.id] else {
            return XCTFail("sync should end idle, got \(String(describing: self.model.syncStates[profile.id]))")
        }
        XCTAssertEqual(self.model.games[profile.id]?.map(\.id), ["fresh", "old"])
        let stored = await store.loadGames(platform: .lichess, username: "alice")
        XCTAssertEqual(Set(stored.map(\.id)), ["old", "fresh"])
        XCTAssertEqual(profileWith(profile.id)?.gameCount, 2)
        // The sync cursor moved to the newest game's day.
        XCTAssertNotEqual(profileWith(profile.id)?.syncCursor,
                          AppModel.dayString(Date(timeIntervalSince1970: 1_699_000_000)))
    }

    func testSyncProfileSurfacesErrors() async throws {
        try await store.saveProfiles([
            PlayerProfile(platform: .lichess, username: "alice", displayName: "Alice",
                          addedAt: Date(), gameCount: 0, joinedAt: nil),
        ])
        await model.load()
        lichess.fetchThrows = true
        let profile = try XCTUnwrap(model.profiles.first)
        await model.syncProfile(profile)
        guard case .error(let message)? = self.model.syncStates[profile.id] else {
            return XCTFail("sync failure should surface as .error, got \(String(describing: self.model.syncStates[profile.id]))")
        }
        XCTAssertFalse(message.isEmpty)
    }

    // MARK: Removal

    func testRemoveProfileClearsStoreData() async throws {
        lichess.profileResult = ("Test", Date())
        lichess.pages = [[game("a", endTime: Date())]]
        try await model.addProfile(platform: .lichess, username: "alice")
        _ = await waitUntil {
            if case .idle? = self.model.syncStates["lichess:alice"] { return true }
            return self.model.syncStates["lichess:alice"] == nil
        }
        let profile = try XCTUnwrap(model.profiles.first)
        model.removeProfile(profile)
        // Removal deletes on a background task; poll until the games are
        // gone from disk.
        var remaining = await store.loadGames(platform: .lichess, username: "alice")
        for _ in 0..<50 where !remaining.isEmpty {
            try? await Task.sleep(nanoseconds: 150_000_000)
            remaining = await store.loadGames(platform: .lichess, username: "alice")
        }
        XCTAssertTrue(remaining.isEmpty, "removal must wipe the account's games")
        XCTAssertTrue(model.profiles.isEmpty)
        // A cancelled download task may leave a benign .idle entry behind;
        // what matters is that the account and its games are gone.
    }

    // MARK: Analyze-all queue (real engine, Quick speed)

    /// One account analyzes at a time: starting a second while the first
    /// runs queues it (FIFO), and the queued run starts only after the
    /// first finishes — the two never analyze concurrently.
    func testAnalyzeAllRunsOneAccountAtATime() async throws {
        try await store.saveProfiles([
            PlayerProfile(platform: .lichess, username: "alice", displayName: "Alice",
                          addedAt: Date(), gameCount: 1, joinedAt: nil),
            PlayerProfile(platform: .lichess, username: "bob", displayName: "Bob",
                          addedAt: Date(), gameCount: 1, joinedAt: nil),
        ])
        // Bob's game is long enough (a legal 15-ply Ruy Lopez line) that
        // his run is observable across polls; overlap with Alice would
        // otherwise be easy to miss.
        let longGame = GameRecord(
            id: "b1", platform: .lichess, white: "bob", black: "alice",
            result: .whiteWin, endTime: Date(timeIntervalSince1970: 1_700_000_000),
            pgnMoves: ["e4", "e5", "Nf3", "Nc6", "Bb5", "a6", "Ba4", "Nf6",
                       "O-O", "Be7", "Re1", "b5", "Bb3", "d6", "c3"],
            endReason: "resigned")
        try await store.saveGames(platform: .lichess, username: "alice", [
            game("a1", endTime: Date(timeIntervalSince1970: 1_700_100_000)),
        ])
        try await store.saveGames(platform: .lichess, username: "bob", [longGame])
        await model.load()
        let alice = try XCTUnwrap(model.profiles.first { $0.username == "alice" })
        let bob = try XCTUnwrap(model.profiles.first { $0.username == "bob" })
        await model.ensureGamesLoaded(for: alice)
        await model.ensureGamesLoaded(for: bob)

        let savedSpeed = UserDefaults.standard.string(forKey: "analysisSpeed")
        UserDefaults.standard.set("Quick (100 ms)", forKey: "analysisSpeed")
        defer { UserDefaults.standard.set(savedSpeed, forKey: "analysisSpeed") }

        // No suspension between the two calls, so Alice's task cannot have
        // started: Bob must land in the queue.
        model.analyzeAll(alice)
        model.analyzeAll(bob)
        XCTAssertEqual(model.queuedAnalyzeAllProfileIds, [bob.id])
        XCTAssertFalse(model.queuedAnalyzeAllProfileIds.contains(alice.id))

        // Watch for overlap, then for completion: Bob's run must be seen
        // analyzing only after Alice's is done, and both must finish.
        var sawOverlap = false
        var bobRan = false
        var finished = false
        let deadline = Date().addingTimeInterval(180)
        while Date() < deadline {
            let aliceAnalyzing: Bool = {
                if case .analyzing? = model.syncStates[alice.id] { return true }
                return false
            }()
            let bobAnalyzing: Bool = {
                if case .analyzing? = model.syncStates[bob.id] { return true }
                return false
            }()
            if aliceAnalyzing && bobAnalyzing {
                sawOverlap = true
                break
            }
            if bobAnalyzing { bobRan = true }
            if bobRan, model.queuedAnalyzeAllProfileIds.isEmpty,
               !aliceAnalyzing, !bobAnalyzing {
                finished = true
                break
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertFalse(sawOverlap, "two accounts must never analyze concurrently")
        XCTAssertTrue(bobRan, "the queued account should start once the first finishes")
        XCTAssertTrue(finished, "both queues should run to completion")

        // And both games really got their analyses.
        let aliceAnalysis = await store.loadAnalysis(
            platform: .lichess, username: "alice", gameId: "a1")
        let bobAnalysis = await store.loadAnalysis(
            platform: .lichess, username: "bob", gameId: "b1")
        XCTAssertNotNil(aliceAnalysis)
        XCTAssertNotNil(bobAnalysis)
    }

    func testAnalyzeAllProcessesSeededGames() async throws {
        // A two-game library, straight into the store.
        try await store.saveProfiles([
            PlayerProfile(platform: .lichess, username: "alice", displayName: "Alice",
                          addedAt: Date(), gameCount: 2, joinedAt: nil),
        ])
        try await store.saveGames(platform: .lichess, username: "alice", [
            game("g1", endTime: Date(timeIntervalSince1970: 1_700_000_000)),
            game("g2", endTime: Date(timeIntervalSince1970: 1_699_900_000)),
        ])
        await model.load()
        let profile = try XCTUnwrap(model.profiles.first)
        // Games load lazily; the queue walks the in-memory library.
        await model.ensureGamesLoaded(for: profile)

        // Quick speed keeps the queue fast; restore afterwards.
        let savedSpeed = UserDefaults.standard.string(forKey: "analysisSpeed")
        UserDefaults.standard.set("Quick (100 ms)", forKey: "analysisSpeed")
        defer { UserDefaults.standard.set(savedSpeed, forKey: "analysisSpeed") }

        model.analyzeAll(profile)
        let done = await waitUntil(90) {
            if case .error = self.model.syncStates[profile.id] { return true }
            if case .idle? = self.model.syncStates[profile.id] { return true }
            return false
        }
        XCTAssertTrue(done, "the analyze-all queue should finish")
        guard case .error(let message)? = self.model.syncStates[profile.id] else {
            // Both games analyzed and persisted.
            for id in ["g1", "g2"] {
                let game = try XCTUnwrap(self.model.games[profile.id]?.first { $0.id == id })
                let analysis = await store.loadAnalysis(
                    platform: .lichess, username: "alice", gameId: id)
                XCTAssertNotNil(analysis, "game \(id) should have a stored analysis")
                XCTAssertEqual(self.model.analysisState(for: game), .complete,
                               "game \(id) should be marked complete")
            }
            return
        }
        XCTFail("the queue failed: \(message)")
    }
}