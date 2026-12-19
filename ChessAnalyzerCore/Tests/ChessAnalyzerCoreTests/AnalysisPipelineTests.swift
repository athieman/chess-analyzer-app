import XCTest
@testable import ChessAnalyzerCore

/// Scripted analyzer: returns canned evaluations keyed by position FEN.
final class ScriptedAnalyzer: PositionAnalyzer {
    var evaluations: [String: PositionEvaluation] = [:]
    var defaultEvaluation = PositionEvaluation(bestUci: "none", bestScoreCp: 0)

    func evaluate(fen: String, movetimeMs: UInt64) throws -> PositionEvaluation {
        evaluations[fen] ?? defaultEvaluation
    }
}

final class AnalysisPipelineTests: XCTestCase {
    /// Three plies from a trivial position script:
    /// f0 (w) plays e2e4, f1 (b) plays e7e5, f2 (w) is final.
    private func makeGame() -> (moves: [AnalyzedMove], fens: [String]) {
        let f0 = "f0 w - - 0 1"
        let f1 = "f1 b - - 0 1"
        let f2 = "f2 w - - 0 1"
        return (
            moves: [
                AnalyzedMove(uci: "e2e4", san: "e4"),
                AnalyzedMove(uci: "e7e5", san: "e5"),
            ],
            fens: [f0, f1, f2]
        )
    }

    func testLossComputationAndClassification() {
        let (moves, fens) = makeGame()
        let analyzer = ScriptedAnalyzer()
        // f0: white best +50 (e2e4 is best). f1: black best +20 (e7e5 is best).
        // f2: white best -10.
        analyzer.evaluations = [
            "f0 w - - 0 1": PositionEvaluation(bestUci: "e2e4", bestSan: "e4", bestScoreCp: 50),
            "f1 b - - 0 1": PositionEvaluation(bestUci: "e7e5", bestSan: "e5", bestScoreCp: 20),
            "f2 w - - 0 1": PositionEvaluation(bestUci: "x", bestSan: nil, bestScoreCp: -10),
        ]

        let analysis = try! analyzeGame(
            moves: moves, fens: fens, analyzer: analyzer,
            movetimeMs: 100, engineInfo: "test"
        )

        XCTAssertEqual(analysis.plies.count, 2)
        // White: eval before +50; after black's best (+20 for black) white's
        // value is -20 -> loss 70.
        XCTAssertEqual(analysis.plies[0].evalBeforeCp, 50)
        XCTAssertEqual(analysis.plies[0].evalAfterCp, -20)
        XCTAssertEqual(analysis.plies[0].cpLoss, 70)
        XCTAssertEqual(analysis.plies[0].classification, .best) // e2e4 was best
        // Black: eval before +20; after white's best (-10 for white) black's
        // value is +10 -> loss 10, and e7e5 was black's best move.
        XCTAssertEqual(analysis.plies[1].cpLoss, 10)
        XCTAssertEqual(analysis.plies[1].classification, .best)
        XCTAssertEqual(analysis.plies[1].color, "b")
    }

    func testNonBestMoveLosses() {
        let (moves, fens) = makeGame()
        let analyzer = ScriptedAnalyzer()
        analyzer.evaluations = [
            // White's best was +50 but the played e2e4 only leaves -251 for
            // white (black best +251 at f1) -> loss 301 -> blunder band.
            "f0 w - - 0 1": PositionEvaluation(bestUci: "d2d4", bestSan: "d4", bestScoreCp: 50),
            "f1 b - - 0 1": PositionEvaluation(bestUci: "x", bestScoreCp: 251),
            "f2 w - - 0 1": PositionEvaluation(bestUci: "x", bestScoreCp: 0),
        ]
        let analysis = try! analyzeGame(
            moves: moves, fens: fens, analyzer: analyzer,
            movetimeMs: 100, engineInfo: "test"
        )
        XCTAssertEqual(analysis.plies[0].classification, .blunder)
        XCTAssertNotNil(analysis.plies[0].explanation)
        XCTAssertTrue(analysis.plies[0].explanation!.contains("d4"))
    }

    func testMateScoresNormalizeAndClassify() {
        let (moves, fens) = makeGame()
        let analyzer = ScriptedAnalyzer()
        analyzer.evaluations = [
            // White can mate in 1 (+9001 normalized) but plays a quiet move
            // leaving only +30 -> huge loss -> blunder, with mate phrasing.
            "f0 w - - 0 1": PositionEvaluation(bestUci: "qh5", bestSan: "Qxf7#", bestScoreCp: 9001),
            "f1 b - - 0 1": PositionEvaluation(bestUci: "x", bestScoreCp: -30),
            "f2 w - - 0 1": PositionEvaluation(bestUci: "x", bestScoreCp: 0),
        ]
        let analysis = try! analyzeGame(
            moves: moves, fens: fens, analyzer: analyzer,
            movetimeMs: 100, engineInfo: "test"
        )
        XCTAssertEqual(analysis.plies[0].classification, .blunder)
        let explanation = analysis.plies[0].explanation ?? ""
        XCTAssertTrue(explanation.contains("checkmate"), explanation)
    }

    func testAccuracyAveraging() {
        let (moves, fens) = makeGame()
        let analyzer = ScriptedAnalyzer()
        analyzer.evaluations = [
            // Consistent script: white +10, black -10, white +10 -> both
            // sides lose 0 cp on every move.
            "f0 w - - 0 1": PositionEvaluation(bestUci: "e2e4", bestScoreCp: 10),
            "f1 b - - 0 1": PositionEvaluation(bestUci: "e7e5", bestScoreCp: -10),
            "f2 w - - 0 1": PositionEvaluation(bestUci: "x", bestScoreCp: 10),
        ]
        let analysis = try! analyzeGame(
            moves: moves, fens: fens, analyzer: analyzer,
            movetimeMs: 100, engineInfo: "test"
        )
        // Both sides lost 0 cp -> 100% accuracy each.
        XCTAssertEqual(analysis.accuracyWhite ?? 0, 100.0, accuracy: 1e-9)
        XCTAssertEqual(analysis.accuracyBlack ?? 0, 100.0, accuracy: 1e-9)
        XCTAssertEqual(analysis.countsWhite["best"], 1)
        XCTAssertEqual(analysis.countsBlack["best"], 1)
    }
}

final class ExplainerTests: XCTestCase {
    func testCheckmatePhrasing() {
        let text = Explainer.explainBestMove(ExplanationContext(
            bestSan: "Qxf7#", evalBestCp: 9001, evalPlayedCp: 30, ply: 9, playedSan: "Qd3"
        ))
        XCTAssertTrue(text.contains("checkmate"), text)
    }

    func testMaterialWinPhrasing() {
        let text = Explainer.explainBestMove(ExplanationContext(
            bestSan: "Rxe8", evalBestCp: 400, evalPlayedCp: 50, ply: 22, playedSan: "Qd2"
        ))
        XCTAssertTrue(text.contains("wins material"), text)
    }

    func testDevelopmentPhrasing() {
        let text = Explainer.explainBestMove(ExplanationContext(
            bestSan: "Nf3", evalBestCp: 20, evalPlayedCp: -10, ply: 5, playedSan: "h3"
        ))
        XCTAssertTrue(text.contains("develops"), text)
    }

    func testCastlingPhrasing() {
        let text = Explainer.explainBestMove(ExplanationContext(
            bestSan: "O-O", evalBestCp: 30, evalPlayedCp: 10, ply: 12, playedSan: "Be3"
        ))
        XCTAssertTrue(text.contains("casts"), text)
    }

    func testLossSentenceIncluded() {
        let text = Explainer.explainBestMove(ExplanationContext(
            bestSan: "Nf3", evalBestCp: 50, evalPlayedCp: -280, ply: 18, playedSan: "??move"
        ))
        XCTAssertTrue(text.contains("330 centipawns"), text)
    }
}