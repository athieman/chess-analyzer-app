import XCTest
@testable import ChessAnalyzer

/// Persistence layer against a temporary store directory: round-trips,
/// corruption tolerance, and the backup export/import merge. Games and
/// analyses never expire on their own; only the store's own layout does.
final class StoreTests: XCTestCase {
    private var store: Store!
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("store-tests-\(UUID().uuidString)", isDirectory: true)
        store = Store(baseURL: tempDir)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        store = nil
        tempDir = nil
        super.tearDown()
    }

    // MARK: Helpers

    private func game(_ id: String, endTime: Date? = nil, moves: [String] = ["e4", "e5"]) -> GameRecord {
        GameRecord(
            id: id, platform: .chesscom, white: "alice", black: "bob",
            result: .whiteWin, endTime: endTime, pgnMoves: moves,
            endReason: "resigned")
    }

    private func analysis() -> GameAnalysis {
        GameAnalysis(
            engineInfo: "test-engine",
            analyzedAtMs: 1_700_000_000_000,
            plies: [
                MoveAssessment(
                    ply: 1, color: "w", uci: "e2e4", san: "e4",
                    evalBeforeCp: 20, evalAfterCp: 25, cpLoss: 5,
                    classification: .best, bestUci: "e2e4", bestSan: "e4",
                    explanation: nil),
            ],
            accuracyWhite: 98.5, accuracyBlack: 91.25,
            countsWhite: ["best": 1], countsBlack: [:])
    }

    // MARK: Round-trips

    func testProfilesRoundTrip() async throws {
        let profile = PlayerProfile(
            platform: .chesscom, username: "alice", displayName: "Alice",
            addedAt: Date(timeIntervalSince1970: 1000), gameCount: 42,
            joinedAt: Date(timeIntervalSince1970: 500))
        try await store.saveProfiles([profile])
        let loaded = await store.loadProfiles()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded[0].username, "alice")
        XCTAssertEqual(loaded[0].gameCount, 42)
    }

    func testGamesRoundTripWithSanitisedFilenames() async throws {
        // chess.com ids contain URL characters; the file name must be safe
        // while the record keeps the original id.
        let id = "https://www.chess.com/game/live/12345?x=1&y=2"
        try await store.saveGames(platform: .chesscom, username: "Al!ce/Bob", [game(id)])
        let loaded = await store.loadGames(platform: .chesscom, username: "Al!ce/Bob")
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded[0].id, id)
        XCTAssertEqual(loaded[0].white, "alice")
        XCTAssertEqual(loaded[0].endReason, "resigned")
    }

    func testGamesLoadNewestFirst() async throws {
        try await store.saveGames(platform: .lichess, username: "alice", [
            game("old", endTime: Date(timeIntervalSince1970: 100)),
            game("new", endTime: Date(timeIntervalSince1970: 900)),
            game("mid", endTime: Date(timeIntervalSince1970: 500)),
        ])
        let loaded = await store.loadGames(platform: .lichess, username: "alice")
        XCTAssertEqual(loaded.map(\.id), ["new", "mid", "old"])
    }

    func testCorruptGameFilesAreSkippedNotFatal() async throws {
        try await store.saveGames(platform: .chesscom, username: "alice", [game("good")])
        // A half-written file (crash mid-save, disk full, …) must not take
        // the whole library down.
        let dir = tempDir
            .appendingPathComponent("games/chesscom/alice", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{not json at all".utf8).write(to: dir.appendingPathComponent("broken.json"))
        let loaded = await store.loadGames(platform: .chesscom, username: "alice")
        XCTAssertEqual(loaded.map(\.id), ["good"])
    }

    func testAnalysisRoundTripAndAnalyzedIds() async throws {
        try await store.saveAnalysis(
            platform: .chesscom, username: "alice", gameId: "g1", analysis: analysis())
        let loaded = await store.loadAnalysis(platform: .chesscom, username: "alice", gameId: "g1")
        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded?.plies.count, 1)
        XCTAssertEqual(loaded?.plies.first?.san, "e4")
        XCTAssertEqual(loaded?.accuracyWhite, 98.5)
        let analyzed = await store.analyzedGameIds(platform: .chesscom, username: "alice")
        XCTAssertEqual(analyzed, ["g1"])
        let missing = await store.loadAnalysis(platform: .chesscom, username: "alice", gameId: "nope")
        XCTAssertNil(missing)
    }

    func testPuzzleRecordDecodesWithoutRevealFields() throws {
        // Records stored before the reveal fields existed must still load
        // (the puzzle screen simply shows no animation for them).
        let json = """
        {"id":"p","profileId":"p","gameId":"g",
         "fen":"8/5k2/6p1/8/8/8/5PPP/6K1 w - - 0 1",
         "color":"w","bestUci":"a1a8","bestSan":"Ra8#","playedSan":"Rhc1",
         "classification":"blunder","opponent":"bob","addedAt":0,
         "solvedCount":0,"lastSolvedAt":null}
        """
        let record = try JSONDecoder().decode(PuzzleRecord.self, from: Data(json.utf8))
        XCTAssertNil(record.setupFen)
        XCTAssertNil(record.lastMove)
        XCTAssertEqual(record.bestSan, "Ra8#")
    }

    func testPuzzlesRoundTrip() async throws {
        let puzzle = PuzzleRecord(
            id: "p/alice/g1#3", profileId: "p", gameId: "g1",
            fen: "8/5k2/6p1/8/8/8/5PPP/6K1 w - - 0 1",
            color: "w", bestUci: "a1a8", bestSan: "Ra8#", playedSan: "Rhc1",
            classification: "blunder", opponent: "bob",
            addedAt: Date(timeIntervalSince1970: 100))
        try await store.savePuzzles([puzzle])
        let loaded = await store.loadPuzzles()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded[0].bestSan, "Ra8#")
    }

    // MARK: Backup

    func testBackupExportImportRoundTrip() async throws {
        try await store.saveProfiles([
            PlayerProfile(
                platform: .lichess, username: "alice", displayName: "Alice",
                addedAt: Date(timeIntervalSince1970: 1000), gameCount: 1, joinedAt: nil),
        ])
        try await store.saveGames(platform: .lichess, username: "alice", [game("g1"), game("g2")])
        try await store.saveAnalysis(
            platform: .lichess, username: "alice", gameId: "g1", analysis: analysis())

        let backupURL = tempDir.appendingPathComponent("backup.json")
        try await store.exportBackup(to: backupURL)

        // Import into a fresh store: everything must arrive.
        let freshDir = tempDir.appendingPathComponent("fresh", isDirectory: true)
        let fresh = Store(baseURL: freshDir)
        let imported = try await fresh.importBackup(from: backupURL)
        XCTAssertEqual(imported, 2)

        let profiles = await fresh.loadProfiles()
        XCTAssertEqual(profiles.map(\.username), ["alice"])
        let games = await fresh.loadGames(platform: .lichess, username: "alice")
        XCTAssertEqual(Set(games.map(\.id)), ["g1", "g2"])
        let carried = await fresh.loadAnalysis(platform: .lichess, username: "alice", gameId: "g1")
        XCTAssertNotNil(carried)
    }

    func testImportKeepsLocalProfileMetadata() async throws {
        let local = PlayerProfile(
            platform: .lichess, username: "alice", displayName: "Alice (local)",
            addedAt: Date(timeIntervalSince1970: 1000), gameCount: 7,
            syncCursor: "cursor-42", joinedAt: Date(timeIntervalSince1970: 1))
        try await store.saveProfiles([local])

        // A backup carrying the SAME profile id with different metadata.
        let backupProfile = PlayerProfile(
            platform: .lichess, username: "alice", displayName: "Alice (backup)",
            addedAt: Date(timeIntervalSinceReferenceDate: 0), gameCount: 999, joinedAt: nil)
        let backup = Store.LibraryBackup(
            exportedAt: Date(), profiles: [backupProfile],
            games: ["lichess/alice": [game("g9")]], analysis: [:])
        let backupURL = tempDir.appendingPathComponent("backup.json")
        try JSONEncoder().encode(backup).write(to: backupURL)

        let imported = try await store.importBackup(from: backupURL)
        XCTAssertEqual(imported, 1, "games import even when the profile is already known")
        let kept = await store.loadProfiles()
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(kept[0].displayName, "Alice (local)", "local sync metadata wins")
        XCTAssertEqual(kept[0].gameCount, 7)
        XCTAssertEqual(kept[0].syncCursor, "cursor-42")
    }

    func testImportRejectsGarbage() async {
        let garbage = tempDir.appendingPathComponent("garbage.json")
        try? Data("definitely not a backup".utf8).write(to: garbage)
        do {
            _ = try await store.importBackup(from: garbage)
            XCTFail("should throw")
        } catch {
            // Any decode error is the expected outcome.
        }
    }

    func testDeleteProfileDataRemovesGamesAndAnalyses() async throws {
        try await store.saveGames(platform: .chesscom, username: "alice", [game("g1")])
        try await store.saveAnalysis(
            platform: .chesscom, username: "alice", gameId: "g1", analysis: analysis())
        try await store.deleteProfileData(platform: .chesscom, username: "alice")
        let gone = await store.loadAnalysis(platform: .chesscom, username: "alice", gameId: "g1")
        XCTAssertNil(gone)
        let games = await store.loadGames(platform: .chesscom, username: "alice")
        XCTAssertTrue(games.isEmpty)
    }

    func testExportBackupReportsGameProgress() async throws {
        try await store.saveGames(platform: .lichess, username: "alice", [
            game("g1", endTime: Date(timeIntervalSince1970: 100)),
            game("g2", endTime: Date(timeIntervalSince1970: 200)),
            game("g3", endTime: Date(timeIntervalSince1970: 300)),
        ])
        let backupURL = tempDir.appendingPathComponent("backup.json")
        var reports: [(Int, Int)] = []
        try await store.exportBackup(to: backupURL) { done, total in
            reports.append((done, total))
        }
        // The total is known before the first decode, and every game is
        // counted exactly once, ending at the full count.
        XCTAssertEqual(reports.first?.1, 3)
        XCTAssertEqual(reports.first?.0, 0)
        XCTAssertEqual(reports.last?.0, 3)
        XCTAssertEqual(reports.last?.1, 3)
        // The document itself is still complete.
        let fresh = Store(baseURL: tempDir.appendingPathComponent("fresh", isDirectory: true))
        let imported = try await fresh.importBackup(from: backupURL)
        XCTAssertEqual(imported, 3)
    }

    func testSlugSanitisation() {
        XCTAssertEqual(Store.slug("MagnusCarlsen"), "magnuscarlsen")
        XCTAssertEqual(Store.slug("a b/c?d"), "a_b_c_d")
    }
}