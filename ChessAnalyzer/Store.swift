import Foundation
import os.log

/// JSON-file persistence: profiles in one index file, one file per game and
/// per game analysis underneath platform/user directories. Simple, auditable,
/// and good enough for thousands of games with lazy loading.
actor Store {
    let baseURL: URL

    init(baseURL: URL? = nil) {
        if let baseURL {
            self.baseURL = baseURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.baseURL = appSupport.appendingPathComponent("ChessAnalyzer", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.baseURL, withIntermediateDirectories: true)
    }

    // MARK: Profiles

    private var profilesURL: URL { baseURL.appendingPathComponent("profiles.json") }

    func loadProfiles() -> [PlayerProfile] {
        guard let data = try? Data(contentsOf: profilesURL),
              let profiles = try? JSONDecoder().decode([PlayerProfile].self, from: data) else {
            return []
        }
        return profiles
    }

    func saveProfiles(_ profiles: [PlayerProfile]) throws {
        let data = try JSONEncoder().encode(profiles)
        try data.write(to: profilesURL, options: .atomic)
    }

    // MARK: Games

    private func gamesDirectory(platform: Platform, username: String) -> URL {
        baseURL
            .appendingPathComponent("games", isDirectory: true)
            .appendingPathComponent(platform.rawValue, isDirectory: true)
            .appendingPathComponent(Self.slug(username), isDirectory: true)
    }

    private func analysisDirectory(platform: Platform, username: String) -> URL {
        baseURL
            .appendingPathComponent("analysis", isDirectory: true)
            .appendingPathComponent(platform.rawValue, isDirectory: true)
            .appendingPathComponent(Self.slug(username), isDirectory: true)
    }

    /// Filesystem-safe stand-in for a username.
    static func slug(_ username: String) -> String {
        let lowered = username.lowercased()
        return String(lowered.map { $0.isLetter || $0.isNumber ? $0 : "_" })
    }

    /// Game ids can contain URL characters (chess.com); sanitise for filenames.
    private func fileName(for id: String) -> String {
        Self.slug(id) + ".json"
    }

    /// UI-test hook: when SEED_TEST_DATA=1, reset the store and write a
    /// tiny synthetic library (one account, two short legal games) so the
    /// UI tests start from a known state on EVERY launch. In-app seeding
    /// (rather than an external script writing the container from the host)
    /// is the only reliable option: which app container the test runner's
    /// app uses can shift between xcodebuild runs. Production never sets
    /// the variable.
    func seedUITestDataIfNeeded() async {
        guard ProcessInfo.processInfo.environment["SEED_TEST_DATA"] == "1" else { return }
        try? FileManager.default.removeItem(at: baseURL)
        try? FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)

        let profile = PlayerProfile(
            platform: .chesscom,
            username: "testuser",
            displayName: "Test User",
            addedAt: Date(timeIntervalSinceReferenceDate: 725_000_000),
            gameCount: 2,
            joinedAt: Date(timeIntervalSinceReferenceDate: 700_000_000))
        try? saveProfiles([profile])

        // Scholar's mate; the profile player is White and wins.
        let scholarsMate = GameRecord(
            id: "ui-test-scholars-mate", platform: .chesscom,
            url: "https://www.chess.com/game/live/1",
            white: "testuser", black: "opponent",
            whiteRating: 1500, blackRating: 1600,
            result: .whiteWin, timeControl: "600+0",
            endTime: Date(timeIntervalSinceReferenceDate: 755_000_000),
            pgnMoves: ["e4", "e5", "Bc4", "Nc6", "Qh5", "Nf6", "Qxf7"],
            endReason: "checkmate")
        // Capture-rich Scandinavian line; the profile player is Black and
        // wins. "e4 d5" from Black's side files under "1...d5".
        let scandinavian = GameRecord(
            id: "ui-test-scandinavian", platform: .chesscom,
            url: "https://www.chess.com/game/live/2",
            white: "opponent", black: "testuser",
            whiteRating: 1500, blackRating: 1600,
            result: .blackWin, timeControl: "600+0",
            endTime: Date(timeIntervalSinceReferenceDate: 755_300_000),
            pgnMoves: ["e4", "d5", "exd5", "c6", "dxc6", "Nxc6", "Bc4", "e5"],
            endReason: "resigned")
        // The player (White) hangs the queen by ignoring the attack — the
        // engine's fixture test proves this classifies as a blunder, so the
        // training-pause journey can rely on the pause firing.
        let queenHang = GameRecord(
            id: "ui-test-queen-hang", platform: .chesscom,
            url: "https://www.chess.com/game/live/3",
            white: "testuser", black: "opponent",
            whiteRating: 1777, blackRating: 1888,
            result: .blackWin, timeControl: "600+0",
            endTime: Date(timeIntervalSinceReferenceDate: 755_400_000),
            pgnMoves: ["e4", "e5", "Qh5", "Nf6", "Nc3"],
            endReason: "resigned")
        // A sparse position with a pawn one step from promotion, for the
        // promotion-picker journey (the explored line branches off it).
        let promotionGame = GameRecord(
            id: "ui-test-promotion", platform: .chesscom,
            url: "https://www.chess.com/game/live/4",
            white: "testuser", black: "opponent",
            whiteRating: 1999, blackRating: 1999,
            result: .whiteWin, timeControl: "600+0",
            endTime: Date(timeIntervalSinceReferenceDate: 755_500_000),
            startFen: "4k3/P7/8/8/8/8/8/4K3 w - - 0 1",
            pgnMoves: ["Kf1", "Kd7", "a8=Q"],
            endReason: "resigned")
        try? saveGames(
            platform: .chesscom, username: "testuser",
            [scholarsMate, scandinavian, queenHang, promotionGame])

        // One deterministic practice puzzle so the Puzzles journey is a real
        // solve, not just a screen render: back-rank mate in one (Ra8#) for
        // the seeded player as White. Rebuilding from analyzed games would
        // replace it, but only the explicit button does that.
        let puzzle = PuzzleRecord(
            id: "\(profile.id)/ui-test-back-rank#1",
            profileId: profile.id, gameId: "ui-test-back-rank",
            fen: "6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1",
            color: "w", bestUci: "a1a8", bestSan: "Ra8#",
            playedSan: "Rhc1", classification: "blunder",
            opponent: "opponent", addedAt: Date(timeIntervalSinceReferenceDate: 755_000_000))
        try? savePuzzles([puzzle])

        // Also clear persisted navigation/sync state: a previous test that
        // opened a game review leaves a resume route in UserDefaults, and
        // the next launch would open ON the review instead of the home
        // screen — the resume feature working exactly as designed, which is
        // precisely why tests must not inherit it.
        UserDefaults.standard.removeObject(forKey: "resumeReview")
        UserDefaults.standard.removeObject(forKey: "pendingAnalyzeAllProfileIds")
    }

    /// All stored games, newest first. Files are read and decoded in
    /// parallel: an archive-sized account is tens of thousands of small
    /// JSON files, and decoding them one at a time took ten-plus seconds
    /// on launch, during which the account page looked empty.
    func loadGames(platform: Platform, username: String) async -> [GameRecord] {
        let started = DispatchTime.now().uptimeNanoseconds
        let directory = gamesDirectory(platform: platform, username: username)
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ) else {
            return []
        }
        let urls = contents.filter { $0.pathExtension == "json" }
        // Chunks instead of one task per file: tens of thousands of
        // individually-scheduled tasks spend more time in task churn than
        // in I/O. Each task reads one decoder and reuses it across its
        // chunk (JSONDecoder creation is not free, and a decoder never
        // crosses tasks).
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        let chunkSize = max(1, Int(urls.count / (cores * 4)))
        let decoded: [GameRecord] = await withTaskGroup(of: [GameRecord].self) { group in
            for chunk in urls.chunked(into: chunkSize) {
                group.addTask {
                    let decoder = JSONDecoder()
                    var out: [GameRecord] = []
                    out.reserveCapacity(chunk.count)
                    for url in chunk {
                        guard let data = try? Data(contentsOf: url) else { continue }
                        if let game = try? decoder.decode(GameRecord.self, from: data) {
                            out.append(game)
                        }
                    }
                    return out
                }
            }
            var games: [GameRecord] = []
            for await part in group { games.append(contentsOf: part) }
            return games
        }
        let sorted = decoded.sorted { ($0.endTime ?? .distantPast) > ($1.endTime ?? .distantPast) }
        let secs = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000
        StartupLog.note("loadGames \(username): \(sorted.count) games in \(String(format: "%.2f", secs))s (\(urls.count) files, chunk \(chunkSize))")
        return sorted
    }

    /// Save games, overwriting records with the same id.
    ///
    /// This used to scan and decode every existing file first, to count how
    /// many games were "new" — a number no caller read. For a large account
    /// that was tens of thousands of file reads and decodes on every sync,
    /// for nothing.
    func saveGames(platform: Platform, username: String, _ games: [GameRecord]) throws {
        let directory = gamesDirectory(platform: platform, username: username)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        for game in games {
            let data = try encoder.encode(game)
            try data.write(to: directory.appendingPathComponent(fileName(for: game.id)), options: .atomic)
        }
    }

    // MARK: Analysis

    func loadAnalysis(platform: Platform, username: String, gameId: String) -> GameAnalysis? {
        let url = analysisDirectory(platform: platform, username: username)
            .appendingPathComponent(fileName(for: gameId))
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(GameAnalysis.self, from: data)
    }

    func saveAnalysis(platform: Platform, username: String, gameId: String, analysis: GameAnalysis) throws {
        let directory = analysisDirectory(platform: platform, username: username)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(analysis)
        try data.write(to: directory.appendingPathComponent(fileName(for: gameId)), options: .atomic)
    }

    // MARK: - Puzzles

    private var puzzlesURL: URL { baseURL.appendingPathComponent("puzzles.json") }

    func loadPuzzles() -> [PuzzleRecord] {
        guard let data = try? Data(contentsOf: puzzlesURL),
              let puzzles = try? JSONDecoder().decode([PuzzleRecord].self, from: data) else {
            return []
        }
        return puzzles
    }

    func savePuzzles(_ puzzles: [PuzzleRecord]) throws {
        let data = try JSONEncoder().encode(puzzles)
        try data.write(to: puzzlesURL, options: .atomic)
    }

    /// The game ids that have a stored analysis for this account — the
    /// candidate pool for building puzzles from the player's own games.
    func analyzedGameIds(platform: Platform, username: String) -> [String] {
        let directory = analysisDirectory(platform: platform, username: username)
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ) else { return [] }
        return contents.filter { $0.pathExtension == "json" }.map { $0.deletingPathExtension().lastPathComponent }
    }

    // MARK: - Backup

    /// A whole-library backup: one JSON file holding profiles, games, and
    /// analyses. A single file is far easier to hand to Files/AirDrop than
    /// a folder, and iOS has no public zip API.
    struct LibraryBackup: Codable {
        var version = 1
        var exportedAt: Date
        var profiles: [PlayerProfile]
        /// "platform/username" -> games.
        var games: [String: [GameRecord]]
        /// "platform/username" -> (game id -> analysis).
        var analysis: [String: [String: GameAnalysis]]
    }

    /// Split a "platform/username" backup key.
    private func splitBackupKey(_ key: String) -> (Platform, String)? {
        guard let slash = key.firstIndex(of: "/"),
              let platform = Platform(rawValue: String(key[key.startIndex..<slash])) else {
            return nil
        }
        return (platform, String(key[key.index(after: slash)...]))
    }

    /// Decode every stored game and analysis into one backup document.
    /// `progress` reports (games decoded, total games) as the game files
    /// are read — an 8,000-game library takes long enough that the UI shows
    /// a bar rather than a spinner.
    func exportBackup(to destination: URL, progress: ((Int, Int) -> Void)? = nil) throws {
        var games: [String: [GameRecord]] = [:]
        var analysis: [String: [String: GameAnalysis]] = [:]
        let gamesRoot = baseURL.appendingPathComponent("games", isDirectory: true)
        // Two passes: list first so the total is known up front, then decode
        // with progress per file.
        var gameFiles: [(platform: Platform, user: String, file: URL)] = []
        if let platformDirs = try? FileManager.default.contentsOfDirectory(at: gamesRoot, includingPropertiesForKeys: nil) {
            for platformDir in platformDirs {
                guard let platform = Platform(rawValue: platformDir.lastPathComponent) else { continue }
                let userDirs = (try? FileManager.default.contentsOfDirectory(at: platformDir, includingPropertiesForKeys: nil)) ?? []
                for userDir in userDirs {
                    let files = (try? FileManager.default.contentsOfDirectory(at: userDir, includingPropertiesForKeys: nil)) ?? []
                    for file in files where file.pathExtension == "json" {
                        gameFiles.append((platform, userDir.lastPathComponent, file))
                    }
                }
            }
        }
        progress?(0, gameFiles.count)
        var decoded = 0
        for entry in gameFiles {
            if let data = try? Data(contentsOf: entry.file),
               let record = try? JSONDecoder().decode(GameRecord.self, from: data) {
                games["\(entry.platform.rawValue)/\(entry.user)", default: []].append(record)
            }
            decoded += 1
            progress?(decoded, gameFiles.count)
        }
        let analysisRoot = baseURL.appendingPathComponent("analysis", isDirectory: true)
        if let platformDirs = try? FileManager.default.contentsOfDirectory(at: analysisRoot, includingPropertiesForKeys: nil) {
            for platformDir in platformDirs {
                let userDirs = (try? FileManager.default.contentsOfDirectory(at: platformDir, includingPropertiesForKeys: nil)) ?? []
                for userDir in userDirs {
                    guard let platform = Platform(rawValue: platformDir.lastPathComponent) else { continue }
                    let files = (try? FileManager.default.contentsOfDirectory(at: userDir, includingPropertiesForKeys: nil)) ?? []
                    var records: [String: GameAnalysis] = [:]
                    for file in files where file.pathExtension == "json" {
                        if let data = try? Data(contentsOf: file),
                           let record = try? JSONDecoder().decode(GameAnalysis.self, from: data) {
                            records[file.deletingPathExtension().lastPathComponent] = record
                        }
                    }
                    if !records.isEmpty {
                        analysis["\(platform.rawValue)/\(userDir.lastPathComponent)"] = records
                    }
                }
            }
        }
        let backup = LibraryBackup(
            exportedAt: Date(), profiles: loadProfiles(), games: games, analysis: analysis)
        let data = try JSONEncoder().encode(backup)
        try data.write(to: destination, options: .atomic)
    }

    /// Merge a backup document into the store. Profiles merge by id (local
    /// records keep their sync metadata); games and analyses are rewritten
    /// through the normal save paths. Returns the number of games imported.
    func importBackup(from url: URL) throws -> Int {
        let data = try Data(contentsOf: url)
        let backup = try JSONDecoder().decode(LibraryBackup.self, from: data)

        var existing = loadProfiles()
        let known = Set(existing.map { $0.id })
        let fresh = backup.profiles.filter { !known.contains($0.id) }
        if !fresh.isEmpty {
            existing.append(contentsOf: fresh)
            try saveProfiles(existing)
        }

        var importedGames = 0
        for (key, records) in backup.games {
            guard let (platform, username) = splitBackupKey(key) else { continue }
            try saveGames(platform: platform, username: username, records)
            importedGames += records.count
        }
        for (key, records) in backup.analysis {
            guard let (platform, username) = splitBackupKey(key) else { continue }
            for (gameId, record) in records {
                try? saveAnalysis(platform: platform, username: username, gameId: gameId, analysis: record)
            }
        }
        return importedGames
    }

    func deleteProfileData(platform: Platform, username: String) throws {
        for directory in [gamesDirectory(platform: platform, username: username),
                          analysisDirectory(platform: platform, username: username)] {
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
        }
    }
}

// MARK: - Codable conformance for the UniFFI-generated analysis types
//
// The bindings are compiled into the app target and don't conform to Codable,
// so persistence gets hand-written conformance here. Analyses on disk are
// kept forward-compatible: unknown classification keys decode to nil rather
// than failing the whole file.

/// Parse a stored classification key; nil for keys from a newer engine build.
private func lenientClassification(_ key: String) -> MoveClassification? {
    switch key {
    case "book": return .book
    case "brilliant": return .brilliant
    case "best": return .best
    case "excellent": return .excellent
    case "good": return .good
    case "inaccuracy": return .inaccuracy
    case "mistake": return .mistake
    case "blunder": return .blunder
    default: return nil
    }
}

extension MoveClassification: Codable {
    public init(from decoder: Decoder) throws {
        let key = try decoder.singleValueContainer().decode(String.self)
        guard let classification = lenientClassification(key) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath,
                                      debugDescription: "Unknown move classification '\(key)'"))
        }
        self = classification
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(key)
    }
}

extension MoveAssessment: Codable {
    private enum CodingKeys: String, CodingKey {
        case ply, color, uci, san
        case evalBeforeCp, evalAfterCp, cpLoss
        case classification, bestUci, bestSan, explanation
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Tolerate unknown classifications from a newer engine build.
        let classification = (try? c.decode(String.self, forKey: .classification))
            .flatMap(lenientClassification)
        self.init(
            ply: try c.decode(UInt32.self, forKey: .ply),
            color: try c.decode(String.self, forKey: .color),
            uci: try c.decode(String.self, forKey: .uci),
            san: try c.decode(String.self, forKey: .san),
            evalBeforeCp: try c.decode(Int32.self, forKey: .evalBeforeCp),
            evalAfterCp: try c.decode(Int32.self, forKey: .evalAfterCp),
            cpLoss: try c.decode(Int32.self, forKey: .cpLoss),
            classification: classification,
            bestUci: try c.decodeIfPresent(String.self, forKey: .bestUci),
            bestSan: try c.decodeIfPresent(String.self, forKey: .bestSan),
            explanation: try c.decodeIfPresent(String.self, forKey: .explanation)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ply, forKey: .ply)
        try c.encode(color, forKey: .color)
        try c.encode(uci, forKey: .uci)
        try c.encode(san, forKey: .san)
        try c.encode(evalBeforeCp, forKey: .evalBeforeCp)
        try c.encode(evalAfterCp, forKey: .evalAfterCp)
        try c.encode(cpLoss, forKey: .cpLoss)
        try c.encodeIfPresent(classification, forKey: .classification)
        try c.encodeIfPresent(bestUci, forKey: .bestUci)
        try c.encodeIfPresent(bestSan, forKey: .bestSan)
        try c.encodeIfPresent(explanation, forKey: .explanation)
    }
}

extension GameAnalysis: Codable {
    private enum CodingKeys: String, CodingKey {
        case engineInfo, analyzedAtMs, plies, accuracyWhite, accuracyBlack
        case countsWhite, countsBlack
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            engineInfo: try c.decode(String.self, forKey: .engineInfo),
            analyzedAtMs: try c.decode(Int64.self, forKey: .analyzedAtMs),
            plies: try c.decode([MoveAssessment].self, forKey: .plies),
            accuracyWhite: try c.decodeIfPresent(Double.self, forKey: .accuracyWhite),
            accuracyBlack: try c.decodeIfPresent(Double.self, forKey: .accuracyBlack),
            countsWhite: try c.decode([String: UInt32].self, forKey: .countsWhite),
            countsBlack: try c.decode([String: UInt32].self, forKey: .countsBlack)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(engineInfo, forKey: .engineInfo)
        try c.encode(analyzedAtMs, forKey: .analyzedAtMs)
        try c.encode(plies, forKey: .plies)
        try c.encodeIfPresent(accuracyWhite, forKey: .accuracyWhite)
        try c.encodeIfPresent(accuracyBlack, forKey: .accuracyBlack)
        try c.encode(countsWhite, forKey: .countsWhite)
        try c.encode(countsBlack, forKey: .countsBlack)
    }
}
/// Launch-path timing logs (category "startup"): how long the game library
/// takes to decode, so regressions are visible in the device console.
enum StartupLog {
    static let log = OSLog(subsystem: "com.andrewthieman.ChessAnalyzer", category: "startup")

    /// Emit one pre-formatted line at the default level.
    static func note(_ message: String) {
        os_log("%{public}@", log: log, type: .default, message)
    }
}

extension Array {
    /// Split into chunks of at most `size` elements.
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        var chunks: [[Element]] = []
        var index = startIndex
        while index < endIndex {
            let remaining = indices.distance(from: index, to: endIndex)
            let end = remaining > size ? indices.index(index, offsetBy: size) : endIndex
            chunks.append(Array(self[index..<end]))
            index = end
        }
        return chunks
    }
}
