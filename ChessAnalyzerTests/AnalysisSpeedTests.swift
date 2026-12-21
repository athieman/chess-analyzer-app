import XCTest
@testable import ChessAnalyzer

@MainActor
final class AnalysisSpeedTests: XCTestCase {
    @MainActor
    private let key = "chesscom/testgame#speed"

    override func tearDown() {
        super.tearDown()
        AnalysisSettings.setSpeedOverride(nil, gameKey: key)
        UserDefaults.standard.removeObject(forKey: "analysisSpeed")
    }

    func testOverrideWinsOverGlobal() {
        UserDefaults.standard.set("Quick (100 ms)", forKey: "analysisSpeed")
        XCTAssertNil(AnalysisSettings.speedOverride(gameKey: key))
        XCTAssertEqual(AnalysisSettings.resolvedSpeedName(gameKey: key), "Quick (100 ms)")

        AnalysisSettings.setSpeedOverride("Deep (10 s)", gameKey: key)
        XCTAssertEqual(AnalysisSettings.speedOverride(gameKey: key), "Deep (10 s)")
        XCTAssertEqual(AnalysisSettings.resolvedSpeedName(gameKey: key), "Deep (10 s)")
        XCTAssertEqual(AnalysisSettings.movetimeMs(gameKey: key), 10_000)
    }

    func testClearingFallsBackToGlobal() {
        UserDefaults.standard.set("Normal (1 s)", forKey: "analysisSpeed")
        AnalysisSettings.setSpeedOverride("Quick (100 ms)", gameKey: key)
        XCTAssertEqual(AnalysisSettings.movetimeMs(gameKey: key), 100)

        AnalysisSettings.setSpeedOverride(nil, gameKey: key)
        XCTAssertNil(AnalysisSettings.speedOverride(gameKey: key))
        XCTAssertEqual(AnalysisSettings.resolvedSpeedName(gameKey: key), "Normal (1 s)")
        XCTAssertEqual(AnalysisSettings.movetimeMs(gameKey: key), 1_000)
    }

    func testUnknownOverrideNamesAreIgnored() {
        AnalysisSettings.setSpeedOverride("Turbo (9 s)", gameKey: key)
        XCTAssertNil(AnalysisSettings.speedOverride(gameKey: key), "unknown names must not stick")
        UserDefaults.standard.set("Turbo (9 s)", forKey: "analysisSpeed")
        XCTAssertEqual(
            AnalysisSettings.resolvedSpeedName(gameKey: key),
            AnalysisSettings.defaultSpeedName, "unknown global names fall back too")
    }

    func testLegacySpeedNamesMigrateForward() {
        // A stored choice from an older version keeps its slot's new budget
        // (Quick->Quick, Normal->Normal, Deep->Deep), not an old ms value.
        UserDefaults.standard.set("Quick (1 s)", forKey: "analysisSpeed")
        XCTAssertEqual(AnalysisSettings.speedName, "Quick (100 ms)")
        XCTAssertEqual(AnalysisSettings.movetimeMs, 100)

        UserDefaults.standard.set("Normal (3 s)", forKey: "analysisSpeed")
        XCTAssertEqual(AnalysisSettings.speedName, "Normal (1 s)")
        XCTAssertEqual(AnalysisSettings.movetimeMs, 1_000)

        // A per-game override stored by an older version migrates on read.
        // The setter only accepts current names (the UI offers just those),
        // so simulate the old stored value directly; the override table lives
        // under this key.
        UserDefaults.standard.set([key: "Deep (5 s)"], forKey: "analysisSpeedOverrides")
        XCTAssertEqual(AnalysisSettings.speedOverride(gameKey: key), "Deep (10 s)")
        UserDefaults.standard.removeObject(forKey: "analysisSpeedOverrides")
    }

    func testOverridesArePerGame() {
        let other = "chesscom/othergame#speed"
        defer { AnalysisSettings.setSpeedOverride(nil, gameKey: other) }
        AnalysisSettings.setSpeedOverride("Deep (10 s)", gameKey: key)
        XCTAssertNil(AnalysisSettings.speedOverride(gameKey: other))
        XCTAssertEqual(AnalysisSettings.resolvedSpeedName(gameKey: other), AnalysisSettings.speedName)
    }

    func testFreshnessTracksTheGameOwnSpeed() {
        UserDefaults.standard.set("Normal (1 s)", forKey: "analysisSpeed")
        let game = GameRecord(
            id: "testgame", platform: .chesscom, white: "a", black: "b",
            result: .draw, pgnMoves: [])
        // The override is keyed by the game's analysis key, exactly as
        // the review toolbar and queue write it.
        let gameKey = AppModel.analysisKey(game)
        defer { AnalysisSettings.setSpeedOverride(nil, gameKey: gameKey) }
        AnalysisSettings.setSpeedOverride("Deep (10 s)", gameKey: gameKey)
        XCTAssertEqual(AppModel.desiredSpeedMs(for: game), 10_000)
        // An analysis stamped at the global speed is stale for THIS game.
        XCTAssertTrue(game.engineInfoHasMovetime(1_000).isStaleForSpeed(10_000))
        XCTAssertFalse(game.engineInfoHasMovetime(10_000).isStaleForSpeed(10_000))
    }
}

private extension GameRecord {
    /// A GameAnalysis-shaped stamp helper for freshness tests: builds the
    /// engineInfo string the app parses ("stamp/<ms>ms").
    func engineInfoHasMovetime(_ ms: UInt64) -> GameAnalysis {
        GameAnalysis(
            engineInfo: "test-engine/\(ms)ms",
            analyzedAtMs: 0,
            plies: [],
            accuracyWhite: nil,
            accuracyBlack: nil,
            countsWhite: [:],
            countsBlack: [:])
    }
}