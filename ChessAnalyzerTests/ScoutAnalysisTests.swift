import XCTest
@testable import ChessAnalyzer

/// Deep-scout aggregation: opponent-perspective accuracy, blunder counts,
/// phase buckets, and the book-move exclusion.
final class ScoutAnalysisTests: XCTestCase {
    private func assessment(ply: UInt32, color: String,
                            classification: MoveClassification?) -> MoveAssessment {
        MoveAssessment(
            ply: ply, color: color, uci: "e2e4", san: "e4",
            evalBeforeCp: 0, evalAfterCp: 0, cpLoss: 0,
            classification: classification, bestUci: nil, bestSan: nil, explanation: nil)
    }

    private func analysis(
        plies: [MoveAssessment],
        accuracyWhite: Double?,
        accuracyBlack: Double?,
        countsWhite: [String: Int] = [:],
        countsBlack: [String: Int] = [:]
    ) -> GameAnalysis {
        GameAnalysis(
            engineInfo: "test", analyzedAtMs: 0, plies: plies,
            accuracyWhite: accuracyWhite, accuracyBlack: accuracyBlack,
            countsWhite: countsWhite.mapValues { UInt32($0) },
            countsBlack: countsBlack.mapValues { UInt32($0) })
    }

    func testSummarizeFromOpponentsPerspective() {
        let bob = "bob"
        // Game 1: Bob is BLACK. His moves: good, mistake, blunder, plus a
        // book move (excluded from rates). White's moves are ignored.
        let game1 = GameRecord(id: "g1", platform: .lichess, white: "alice", black: "bob",
                               result: .blackWin, pgnMoves: ["e4"])
        let a1 = analysis(
            plies: [
                assessment(ply: 5, color: "w", classification: .blunder),   // not Bob
                assessment(ply: 10, color: "b", classification: .good),
                assessment(ply: 20, color: "b", classification: .mistake),
                assessment(ply: 30, color: "b", classification: .blunder),
                assessment(ply: 1, color: "b", classification: .book),
            ],
            accuracyWhite: 50, accuracyBlack: 90,
            countsWhite: ["blunder": 1],
            countsBlack: ["good": 1, "mistake": 1, "blunder": 1, "book": 1])
        // Game 2: Bob is WHITE, one middlegame mistake.
        let game2 = GameRecord(id: "g2", platform: .lichess, white: "bob", black: "alice",
                               result: .whiteWin, pgnMoves: ["d4"])
        let a2 = analysis(
            plies: [assessment(ply: 100, color: "w", classification: .mistake)],
            accuracyWhite: 80, accuracyBlack: 55,
            countsWhite: ["mistake": 1], countsBlack: [:])

        let summary = ScoutAnalysis.summarize(
            [(game: game1, analysis: a1), (game: game2, analysis: a2)], username: bob)

        XCTAssertEqual(summary.gamesAnalyzed, 2)
        XCTAssertEqual(summary.avgAccuracy ?? 0, 85, accuracy: 0.001)
        XCTAssertEqual(summary.blunders, 1)
        // 4 non-book moves (3 + 1), 3 of them mistakes/blunders.
        XCTAssertEqual(summary.mistakeBlunderRate ?? 0, 75, accuracy: 0.001)
        XCTAssertEqual(summary.counts["blunder"], 1)
        XCTAssertEqual(summary.counts["good"], 1)

        // Phases: plies 10/20/30 are opening, ply 100 middlegame.
        XCTAssertEqual(summary.phases.count, 2)
        let opening = summary.phases.first { $0.name == "Opening" }
        let middlegame = summary.phases.first { $0.name == "Middlegame" }
        XCTAssertEqual(opening?.moves, 3)
        XCTAssertEqual(opening?.mistakeBlunderRate ?? 0, 200.0 / 3, accuracy: 0.001)
        XCTAssertEqual(middlegame?.moves, 1)
        XCTAssertEqual(middlegame?.mistakeBlunderRate ?? 0, 100, accuracy: 0.001)
    }

    func testPhaseBoundaries() {
        XCTAssertEqual(ScoutAnalysis.Phase.phase(forPly: 40), .opening)
        XCTAssertEqual(ScoutAnalysis.Phase.phase(forPly: 41), .middlegame)
        XCTAssertEqual(ScoutAnalysis.Phase.phase(forPly: 120), .middlegame)
        XCTAssertEqual(ScoutAnalysis.Phase.phase(forPly: 121), .endgame)
    }

    func testNoMatchingGamesIsEmpty() {
        let game = GameRecord(id: "g", platform: .lichess, white: "alice", black: "bob",
                              result: .draw, pgnMoves: ["e4"])
        let summary = ScoutAnalysis.summarize(
            [(game: game, analysis: analysis(plies: [], accuracyWhite: nil, accuracyBlack: nil))],
            username: "carol") // not a player in the game
        XCTAssertEqual(summary.gamesAnalyzed, 0)
        XCTAssertNil(summary.avgAccuracy)
        XCTAssertTrue(summary.phases.isEmpty)
    }
}