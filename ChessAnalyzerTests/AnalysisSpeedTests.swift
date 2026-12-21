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
        UserDefaults.standard.set("Quick (1 s)", forKey: "analysisSpeed")
        XCTAssertNil(AnalysisSettings.speedOverride(gameKey: key))
        XCTAssertEqual(AnalysisSettings.resolvedSpeedName(gameKey: key), "Quick (1 s)")

        AnalysisSettings.setSpeedOverride("Deep (5 s)", gameKey: key)
        XCTAssertEqual(AnalysisSettings.speedOverride(gameKey: key), "Deep (5 s)")
        XCTAssertEqual(AnalysisSettings.resolvedSpeedName(gameKey: key), "Deep (5 s)")
        XCTAssertEqual(AnalysisSettings.movetimeMs(gameKey: key), 5_000)
    }

    func testClearingFallsBackToGlobal() {
        UserDefaults.standard.set("Normal (3 s)", forKey: "analysisSpeed")
        AnalysisSettings.setSpeedOverride("Quick (1 s)", gameKey: key)
        XCTAssertEqual(AnalysisSettings.movetimeMs(gameKey: key), 1_000)

        AnalysisSettings.setSpeedOverride(nil, gameKey: key)
        XCTAssertNil(AnalysisSettings.speedOverride(gameKey: key))
        XCTAssertEqual(AnalysisSettings.resolvedSpeedName(gameKey: key), "Normal (3 s)")
        XCTAssertEqual(AnalysisSettings.movetimeMs(gameKey: key), 3_000)
    }

    func testUnknownOverrideNamesAreIgnored() {
        AnalysisSettings.setSpeedOverride("Turbo (9 s)", gameKey: key)
        XCTAssertNil(AnalysisSettings.speedOverride(gameKey: key), "unknown names must not stick")
        UserDefaults.standard.set("Turbo (9 s)", forKey: "analysisSpeed")
        XCTAssertEqual(
            AnalysisSettings.resolvedSpeedName(gameKey: key),
            AnalysisSettings.defaultSpeedName, "unknown global names fall back too")
    }

    func testOverridesArePerGame() {
        let other = "chesscom/othergame#speed"
        defer { AnalysisSettings.setSpeedOverride(nil, gameKey: other) }
        AnalysisSettings.setSpeedOverride("Deep (5 s)", gameKey: key)
        XCTAssertNil(AnalysisSettings.speedOverride(gameKey: other))
        XCTAssertEqual(AnalysisSettings.resolvedSpeedName(gameKey: other), AnalysisSettings.speedName)
    }

    func testFreshnessTracksTheGameOwnSpeed() {
        UserDefaults.standard.set("Normal (3 s)", forKey: "analysisSpeed")
        let game = GameRecord(
            id: "testgame", platform: .chesscom, white: "a", black: "b",
            result: .draw, pgnMoves: [])
        // The override is keyed by the game's analysis key, exactly as
        // the review toolbar and queue write it.
        let gameKey = AppModel.analysisKey(game)
        defer { AnalysisSettings.setSpeedOverride(nil, gameKey: gameKey) }
        AnalysisSettings.setSpeedOverride("Deep (5 s)", gameKey: gameKey)
        XCTAssertEqual(AppModel.desiredSpeedMs(for: game), 5_000)
        // An analysis stamped at the global speed is stale for THIS game.
        XCTAssertTrue(game.engineInfoHasMovetime(3_000).isStaleForSpeed(5_000))
        XCTAssertFalse(game.engineInfoHasMovetime(5_000).isStaleForSpeed(5_000))
    }
}

private extension GameRecord {
    /// A GameAnalysis-shaped stamp helper for freshness tests: builds the
    /// engineInfo string the app parses ("stamp/<ms>ms").
    func engineInfoHasMovetime(_ ms: UInt64) -> GameAnalysis {
        GameAnalysis(
            engineInfo: "hobbes-test/\(ms)ms",
            analyzedAtMs: 0,
            plies: [],
            accuracyWhite: nil,
            accuracyBlack: nil,
            countsWhite: [:],
            countsBlack: [:])
    }
}
