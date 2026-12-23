import Foundation
import os.log

/// Persistence: profiles, puzzles, and the backup format are small JSON
/// files; games and analyses live in one SQLite database (the source of
/// truth — the old one-file-per-record layout is migrated into it lazily,
/// per account, on first read).
actor Store {
    let baseURL: URL

    /// The library database. nil only if it failed to open (logged); every
    /// read then yields empty and every write throws, which is loud enough
    /// to notice without corrupting anything.
    private let database: Database?

    init(baseURL: URL? = nil) {
        if let baseURL {
            self.baseURL = baseURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let storeDir = appSupport.appendingPathComponent("ChessReviewer", isDirectory: true)
            // Builds between the rename and the bundle-id switch wrote the
            // library under the old directory name inside the SAME
            // container; adopt it rather than appear to lose it.
            let legacyDir = appSupport.appendingPathComponent("ChessAnalyzer", isDirectory: true)
            if !FileManager.default.fileExists(atPath: storeDir.path),
               FileManager.default.fileExists(atPath: legacyDir.path) {
                try? FileManager.default.moveItem(at: legacyDir, to: storeDir)
            }
            self.baseURL = storeDir
        }
        try? FileManager.default.createDirectory(at: self.baseURL, withIntermediateDirectories: true)
        do {
            database = try Database(url: self.baseURL.appendingPathComponent("chessanalyzer.sqlite"))
        } catch {
            StartupLog.note("database open failed — \(error.localizedDescription)")
            database = nil
        }
    }

    private var databaseUnavailable: Error {
        NSError(domain: "ChessReviewer", code: 20,
                userInfo: [NSLocalizedDescriptionKey: "The library database is unavailable."])
    }

    /// Close the database (tests only: so deleting the store directory
    /// afterwards doesn't unlink open files).
    func closeDatabase() {
        database?.close()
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

    /// UI-test hook: when SEED_TEST_DATA=1, reset the store and write a
    /// tiny synthetic library (one account, two short legal games) so the
    /// UI tests start from a known state on EVERY launch. In-app seeding
    /// (rather than an external script writing the container from the host)
    /// is the only reliable option: which app container the test runner's
    /// app uses can shift between xcodebuild runs. Production never sets
    /// the variable.
    func seedUITestDataIfNeeded() async {
        guard ProcessInfo.processInfo.environment["SEED_TEST_DATA"] == "1" else { return }
        // Wipe the tables and the small JSON files. Deleting the store
        // directory outright would unlink the OPEN database file from
        // under SQLite, so the rows go instead.
        if let database {
            try? database.execute("DELETE FROM games")
            try? database.execute("DELETE FROM analyses")
        }
        for item in ["profiles.json", "puzzles.json", "games", "analysis", "caches"] {
            try? FileManager.default.removeItem(at: baseURL.appendingPathComponent(item))
        }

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

        // A real game (Nakamura–Carlsen, chess.com, Sept 2026) bundled as a
        // JSON resource, for the store-screenshot journey that needs honest
        // eval bars and a genuine blunder to pause on. The synthetic games
        // above are fine for layout tests; their positions make nonsense
        // evals, and screenshots must not ship nonsense.
        if let url = Bundle.main.url(forResource: "carlsen-nakamura", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let real = try? JSONDecoder().decode(GameRecord.self, from: data) {
            try? saveGames(platform: .chesscom, username: "testuser", [real])
        }

        // Also clear persisted navigation/sync state: a previous test that
        // opened a game review leaves a resume route in UserDefaults, and
        // the next launch would open ON the review instead of the home
        // screen — the resume feature working exactly as designed, which is
        // precisely why tests must not inherit it.
        UserDefaults.standard.removeObject(forKey: "resumeReview")
        UserDefaults.standard.removeObject(forKey: "pendingAnalyzeAllProfileIds")
        // Training scope, set for the store-screenshot journey: pause on
        // either side's moves (the demo player is in none of its games), but
        // on mistakes and blunders only — the shot must show a real blunder,
        // not the first early inaccuracy. Set here rather than by tapping
        // settings rows, which sit below the fold and resist test taps.
        UserDefaults.standard.set(true, forKey: "trainingEnabled")
        UserDefaults.standard.set(true, forKey: "trainingIncludesOpponentMoves")
        UserDefaults.standard.set(false, forKey: "trainingIncludesInaccuracies")
    }

    /// All stored games, newest first.
    ///
    /// The database is the source of truth: one query per account, then a
    /// chunked decode off the actor. Accounts still in the old
    /// one-file-per-record layout are migrated into it lazily on first
    /// read (`migrateLegacyAccountIfNeeded`).
    func loadGames(platform: Platform, username: String) async -> [GameRecord] {
        let started = DispatchTime.now().uptimeNanoseconds
        guard let database else { return [] }
        await migrateLegacyAccountIfNeeded(platform: platform, username: username)
        var blobs: [Data] = []
        do {
            try database.query(
                "SELECT data FROM games WHERE platform = ? AND username = ?",
                [.text(platform.rawValue), .text(username)]
            ) { row in
                if let data = row.blob(0) { blobs.append(data) }
            }
        } catch {
            StartupLog.note("loadGames \(username) failed — \(error.localizedDescription)")
            return []
        }
        // Decode off-actor in chunks: one task per record would spend more
        // time in scheduling churn than in I/O for an archive-sized
        // library, and decoding on the actor's own thread would stall
        // every other Store operation while it ran.
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        let chunkSize = max(1, Int(blobs.count / (cores * 4)))
        var items: [GameRecord] = []
        await withTaskGroup(of: [GameRecord].self) { group in
            for chunk in blobs.chunked(into: chunkSize) {
                group.addTask {
                    let decoder = JSONDecoder()
                    var out: [GameRecord] = []
                    out.reserveCapacity(chunk.count)
                    for data in chunk {
                        if let game = try? decoder.decode(GameRecord.self, from: data) {
                            out.append(game)
                        }
                    }
                    return out
                }
            }
            for await part in group { items.append(contentsOf: part) }
        }
        items.sort { ($0.endTime ?? .distantPast) > ($1.endTime ?? .distantPast) }
        let secs = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000
        StartupLog.note("loadGames \(username): \(items.count) games in \(String(format: "%.2f", secs))s (database)")
        return items
    }

    /// Every stored analysis for one account, keyed by game id.
    func loadAnalyses(platform: Platform, username: String) async -> [String: GameAnalysis] {
        let started = DispatchTime.now().uptimeNanoseconds
        guard let database else { return [:] }
        await migrateLegacyAccountIfNeeded(platform: platform, username: username)
        var rows: [(gameId: String, data: Data)] = []
        do {
            try database.query(
                "SELECT game_id, data FROM analyses WHERE platform = ? AND username = ?",
                [.text(platform.rawValue), .text(username)]
            ) { row in
                guard let gameId = row.text(0), let data = row.blob(1) else { return }
                rows.append((gameId, data))
            }
        } catch {
            StartupLog.note("loadAnalyses \(username) failed — \(error.localizedDescription)")
            return [:]
        }
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        let chunkSize = max(1, Int(rows.count / (cores * 4)))
        var items: [String: GameAnalysis] = [:]
        await withTaskGroup(of: [(String, GameAnalysis)].self) { group in
            for chunk in rows.chunked(into: chunkSize) {
                group.addTask {
                    let decoder = JSONDecoder()
                    var out: [(String, GameAnalysis)] = []
                    out.reserveCapacity(chunk.count)
                    for entry in chunk {
                        if let analysis = try? decoder.decode(GameAnalysis.self, from: entry.data) {
                            out.append((entry.gameId, analysis))
                        }
                    }
                    return out
                }
            }
            for await part in group {
                for (gameId, analysis) in part { items[gameId] = analysis }
            }
        }
        let secs = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000
        StartupLog.note("loadAnalyses \(username): \(items.count) analyses in \(String(format: "%.2f", secs))s (database)")
        return items
    }

    // MARK: - Legacy file layout migration

    /// Move an account's one-file-per-record library into the database,
    /// lazily, on the account's first read. The old directories are
    /// removed only once their rows are committed, so a crash mid-way just
    /// repeats the migration on the next launch — `INSERT OR IGNORE`
    /// makes it idempotent, and a database row that already exists (a
    /// later sync that beat the migration) wins over the legacy file.
    private func migrateLegacyAccountIfNeeded(platform: Platform, username: String) async {
        guard let database else { return }
        let fm = FileManager.default
        let gameDir = gamesDirectory(platform: platform, username: username)
        let analysisDir = analysisDirectory(platform: platform, username: username)
        let hasGames = fm.fileExists(atPath: gameDir.path)
        let hasAnalyses = fm.fileExists(atPath: analysisDir.path)
        guard hasGames || hasAnalyses else { return }

        // Games first: legacy analysis file names are slugs of game ids,
        // so the games pass builds the name -> real id map the analyses
        // pass needs to key rows by game id.
        var idByLegacyName: [String: String] = [:]
        if hasGames {
            do {
                idByLegacyName = try await migrateLegacyGames(
                    platform: platform, username: username, directory: gameDir)
            } catch {
                StartupLog.note("legacy games migration failed (\(username)) — \(error.localizedDescription)")
                return
            }
        }
        if hasAnalyses {
            do {
                try await migrateLegacyAnalyses(
                    platform: platform, username: username, directory: analysisDir,
                    idByLegacyName: idByLegacyName)
            } catch {
                StartupLog.note("legacy analyses migration failed (\(username)) — \(error.localizedDescription)")
                return
            }
        }
        for directory in [gameDir, analysisDir] {
            try? fm.removeItem(at: directory)
        }
        // Bundle caches from pre-database builds are superseded.
        let caches = baseURL.appendingPathComponent("caches", isDirectory: true)
        try? fm.removeItem(at: caches.appendingPathComponent(
            "\(platform.rawValue)-\(Self.slug(username)).games.json"))
        try? fm.removeItem(at: caches.appendingPathComponent(
            "analysis-\(platform.rawValue)-\(Self.slug(username)).json"))
        StartupLog.note("migrated legacy files into the database (\(username))")
    }

    /// Insert every decodable legacy game file as a row; returns the
    /// slug(game id) -> game id map the analyses pass needs. Corrupt files
    /// are skipped (they are garbage either way, and the caller removes the
    /// directory once the rows are committed). A crash before the commit
    /// rolls the transaction back, and the next launch retries the whole
    /// directory — `INSERT OR IGNORE` makes the repeat harmless.
    private func migrateLegacyGames(
        platform: Platform, username: String, directory: URL
    ) async throws -> [String: String] {
        guard let database else { throw databaseUnavailable }
        let fm = FileManager.default
        let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        var dataByName: [String: Data] = [:]
        for file in files {
            if let data = try? Data(contentsOf: file) {
                dataByName[file.deletingPathExtension().lastPathComponent] = data
            }
        }
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        let chunkSize = max(1, Int(dataByName.count / (cores * 4)))
        var decoded: [String: GameRecord] = [:]
        await withTaskGroup(of: [String: GameRecord].self) { group in
            for chunk in Array(dataByName).chunked(into: chunkSize) {
                group.addTask {
                    let decoder = JSONDecoder()
                    var out: [String: GameRecord] = [:]
                    for (name, data) in chunk {
                        if let game = try? decoder.decode(GameRecord.self, from: data) {
                            out[name] = game
                        }
                    }
                    return out
                }
            }
            for await part in group {
                for (name, game) in part { decoded[name] = game }
            }
        }
        try database.transaction {
            for (name, game) in decoded {
                guard let data = dataByName[name] else { continue }
                try database.execute(
                    "INSERT OR IGNORE INTO games (platform, username, game_id, data) VALUES (?, ?, ?, ?)",
                    [.text(platform.rawValue), .text(username), .text(game.id), .blob(data)])
            }
        }
        var idByLegacyName: [String: String] = [:]
        for game in decoded.values {
            idByLegacyName[Self.slug(game.id)] = game.id
        }
        return idByLegacyName
    }

    /// Insert every decodable legacy analysis file, remapping the
    /// slug-based file names back to real game ids via the games pass's
    /// map. An analysis whose game never migrated (an orphan) keeps its
    /// file name as the id, same as before.
    private func migrateLegacyAnalyses(
        platform: Platform, username: String, directory: URL,
        idByLegacyName: [String: String]
    ) async throws {
        guard let database else { throw databaseUnavailable }
        let fm = FileManager.default
        let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        var entries: [(gameId: String, data: Data)] = []
        entries.reserveCapacity(files.count)
        for file in files {
            guard let data = try? Data(contentsOf: file) else { continue }
            let legacyName = file.deletingPathExtension().lastPathComponent
            entries.append((idByLegacyName[legacyName] ?? legacyName, data))
        }
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        let chunkSize = max(1, Int(entries.count / (cores * 4)))
        var decoded: [(gameId: String, data: Data)] = []
        await withTaskGroup(of: [(gameId: String, data: Data)].self) { group in
            for chunk in entries.chunked(into: chunkSize) {
                group.addTask {
                    let decoder = JSONDecoder()
                    var out: [(gameId: String, data: Data)] = []
                    for entry in chunk {
                        if (try? decoder.decode(GameAnalysis.self, from: entry.data)) != nil {
                            out.append((entry.gameId, entry.data))
                        }
                    }
                    return out
                }
            }
            for await part in group { decoded.append(contentsOf: part) }
        }
        try database.transaction {
            for entry in decoded {
                try database.execute(
                    "INSERT OR IGNORE INTO analyses (platform, username, game_id, data) VALUES (?, ?, ?, ?)",
                    [.text(platform.rawValue), .text(username), .text(entry.gameId), .blob(entry.data)])
            }
        }
    }

    /// Save games, overwriting records with the same id. One transaction,
    /// so a sync is all-or-nothing: a crash mid-write leaves the previous
    /// library intact.
    func saveGames(platform: Platform, username: String, _ games: [GameRecord]) throws {
        guard let database else { throw databaseUnavailable }
        let encoder = JSONEncoder()
        try database.transaction {
            for game in games {
                let data = try encoder.encode(game)
                try database.execute(
                    "INSERT OR REPLACE INTO games (platform, username, game_id, data) VALUES (?, ?, ?, ?)",
                    [.text(platform.rawValue), .text(username), .text(game.id), .blob(data)])
            }
        }
    }

    // MARK: Analysis

    func loadAnalysis(platform: Platform, username: String, gameId: String) -> GameAnalysis? {
        guard let database else { return nil }
        var analysis: GameAnalysis?
        try? database.query(
            "SELECT data FROM analyses WHERE platform = ? AND username = ? AND game_id = ?",
            [.text(platform.rawValue), .text(username), .text(gameId)]
        ) { row in
            guard analysis == nil, let data = row.blob(0) else { return }
            analysis = try? JSONDecoder().decode(GameAnalysis.self, from: data)
        }
        return analysis
    }

    func saveAnalysis(platform: Platform, username: String, gameId: String, analysis: GameAnalysis) throws {
        guard let database else { throw databaseUnavailable }
        let data = try JSONEncoder().encode(analysis)
        try database.execute(
            "INSERT OR REPLACE INTO analyses (platform, username, game_id, data) VALUES (?, ?, ?, ?)",
            [.text(platform.rawValue), .text(username), .text(gameId), .blob(data)])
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
        guard let database else { return [] }
        var ids: [String] = []
        try? database.query(
            "SELECT game_id FROM analyses WHERE platform = ? AND username = ?",
            [.text(platform.rawValue), .text(username)]
        ) { row in
            if let id = row.text(0) { ids.append(id) }
        }
        return ids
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
    /// `progress` reports (games decoded, total games) as the game rows
    /// stream out of the database — an 8,000-game library takes long enough
    /// that the UI shows a bar rather than a spinner.
    func exportBackup(to destination: URL, progress: ((Int, Int) -> Void)? = nil) throws {
        guard let database else { throw databaseUnavailable }
        var games: [String: [GameRecord]] = [:]
        var analysis: [String: [String: GameAnalysis]] = [:]

        // The total is known before the first decode so the UI can draw the
        // whole bar up front.
        var total = 0
        try database.query("SELECT COUNT(*) FROM games") { row in
            total = Int(row.int64(0))
        }
        progress?(0, total)
        var decoded = 0
        try database.query("SELECT platform, username, data FROM games") { row in
            guard let platform = row.text(0), let username = row.text(1),
                  let data = row.blob(2),
                  let record = try? JSONDecoder().decode(GameRecord.self, from: data) else { return }
            games["\(platform)/\(username)", default: []].append(record)
            decoded += 1
            progress?(decoded, total)
        }
        try database.query("SELECT platform, username, game_id, data FROM analyses") { row in
            guard let platform = row.text(0), let username = row.text(1),
                  let gameId = row.text(2), let data = row.blob(3),
                  let record = try? JSONDecoder().decode(GameAnalysis.self, from: data) else { return }
            analysis["\(platform)/\(username)", default: [:]][gameId] = record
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
        guard let database else { throw databaseUnavailable }
        try database.execute(
            "DELETE FROM games WHERE platform = ? AND username = ?",
            [.text(platform.rawValue), .text(username)])
        try database.execute(
            "DELETE FROM analyses WHERE platform = ? AND username = ?",
            [.text(platform.rawValue), .text(username)])
        // Directories for accounts that were never migrated, plus the
        // bundle caches from pre-database builds.
        for directory in [gamesDirectory(platform: platform, username: username),
                          analysisDirectory(platform: platform, username: username)] {
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
        }
        let caches = baseURL.appendingPathComponent("caches", isDirectory: true)
        try? FileManager.default.removeItem(at: caches.appendingPathComponent(
            "\(platform.rawValue)-\(Self.slug(username)).games.json"))
        try? FileManager.default.removeItem(at: caches.appendingPathComponent(
            "analysis-\(platform.rawValue)-\(Self.slug(username)).json"))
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
    static let log = OSLog(subsystem: "com.andrewthieman.ChessReviewer", category: "startup")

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
