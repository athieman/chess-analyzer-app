import XCTest
@testable import ChessReviewer

/// Pure logic extracted from the review screen: evaluation-bar inputs
/// (`ReviewEval`) and end-of-game wording (`GameEnd`).
final class ReviewLogicTests: XCTestCase {
    // MARK: Helpers

    private func assessment(
        color: String,
        before: Int32 = 0,
        after: Int32 = 0
    ) -> MoveAssessment {
        MoveAssessment(
            ply: 1, color: color, uci: "e2e4", san: "e4",
            evalBeforeCp: before, evalAfterCp: after, cpLoss: 0,
            classification: nil, bestUci: nil, bestSan: nil, explanation: nil)
    }

    // MARK: ReviewEval.evalCp

    func testPlaybackEvalsFlipBlackToWhiteFrame() {
        let white = assessment(color: "w", after: 120)
        let black = assessment(color: "b", after: 120)
        XCTAssertEqual(
            ReviewEval.evalCp(lineEvalScore: nil, lineFen: nil, paused: false,
                              trainingAssessment: nil, assessment: white),
            120)
        XCTAssertEqual(
            ReviewEval.evalCp(lineEvalScore: nil, lineFen: nil, paused: false,
                              trainingAssessment: nil, assessment: black),
            -120)
    }

    func testTrainingPauseUsesTheBeforeEvaluation() {
        let paused = assessment(color: "w", before: 300, after: -250)
        XCTAssertEqual(
            ReviewEval.evalCp(lineEvalScore: nil, lineFen: nil, paused: true,
                              trainingAssessment: paused, assessment: assessment(color: "w", after: 999)),
            300,
            "the pause shows the pre-move position; the main line is irrelevant")
    }

    func testTrainingPauseWithoutAssessmentReadsZero() {
        // A training pause whose ply has no assessment must not fall back
        // to the main line's assessment (the original guard returned 0).
        XCTAssertEqual(
            ReviewEval.evalCp(lineEvalScore: nil, lineFen: nil, paused: true,
                              trainingAssessment: nil, assessment: assessment(color: "w", after: 500)),
            0)
    }

    func testExploredStepTakesPrecedenceAndFlipsBySideToMove() {
        let whiteToMove = "r3k2r/8/8/8/8/8/8/R3K2R w Kkq - 0 1"
        let blackToMove = "r3k2r/8/8/8/8/8/8/R3K2R b Kkq - 0 1"
        XCTAssertEqual(
            ReviewEval.evalCp(lineEvalScore: 42, lineFen: whiteToMove, paused: false,
                              trainingAssessment: nil, assessment: assessment(color: "b", after: -999)),
            42)
        XCTAssertEqual(
            ReviewEval.evalCp(lineEvalScore: 42, lineFen: blackToMove, paused: false,
                              trainingAssessment: nil, assessment: nil),
            -42)
    }

    func testNoInputsReadsZero() {
        XCTAssertEqual(
            ReviewEval.evalCp(lineEvalScore: nil, lineFen: nil, paused: false,
                              trainingAssessment: nil, assessment: nil),
            0)
    }

    // MARK: ReviewEval.mateIn

    func testLineModeReportsItsOwnMateDistanceOnly() {
        XCTAssertEqual(
            ReviewEval.mateIn(lineMode: true, lineEvalMate: 3, paused: false,
                              assessment: assessment(color: "w", after: 9016)),
            3)
        // A step still searching reports no mate — no main-line fallback.
        XCTAssertNil(
            ReviewEval.mateIn(lineMode: true, lineEvalMate: nil, paused: false,
                              assessment: assessment(color: "w", after: 9016)))
        XCTAssertNil(
            ReviewEval.mateIn(lineMode: true, lineEvalMate: 0, paused: false,
                              assessment: nil))
    }

    func testNormalizedMateScaleBecomesMoveCount() {
        XCTAssertEqual(
            ReviewEval.mateIn(lineMode: false, lineEvalMate: nil, paused: false,
                              assessment: assessment(color: "w", after: 9016)),
            16)
        XCTAssertEqual(
            ReviewEval.mateIn(lineMode: false, lineEvalMate: nil, paused: false,
                              assessment: assessment(color: "b", after: -9005)),
            5)
        XCTAssertNil(
            ReviewEval.mateIn(lineMode: false, lineEvalMate: nil, paused: false,
                              assessment: assessment(color: "w", after: 250)))
    }

    func testTrainingPauseHasNoMateLabel() {
        XCTAssertNil(
            ReviewEval.mateIn(lineMode: false, lineEvalMate: nil, paused: true,
                              assessment: assessment(color: "w", after: 9016)))
    }

    // MARK: ReviewEval.whiteShare

    func testWhiteShareIsMonotonicAndCentered() {
        XCTAssertEqual(ReviewEval.whiteShare(centipawns: 0), 0.5, accuracy: 1e-9)
        XCTAssertLessThan(ReviewEval.whiteShare(centipawns: -100), 0.5)
        XCTAssertGreaterThan(ReviewEval.whiteShare(centipawns: 100), 0.5)
        XCTAssertGreaterThan(ReviewEval.whiteShare(centipawns: 3000), 0.999)
        XCTAssertLessThan(ReviewEval.whiteShare(centipawns: -3000), 0.001)
    }

    // MARK: GameEnd.message

    private func record(result: GameResult, endReason: String? = nil) -> GameRecord {
        GameRecord(
            id: "g", platform: .lichess, white: "amy", black: "bo",
            result: result, pgnMoves: ["e4"], endReason: endReason)
    }

    func testEndReasonWordings() {
        XCTAssertEqual(GameEnd.message(record(result: .whiteWin, endReason: "checkmate")),
                       "amy wins by checkmate")
        XCTAssertEqual(GameEnd.message(record(result: .blackWin, endReason: "resigned")),
                       "bo wins by resignation")
        XCTAssertEqual(GameEnd.message(record(result: .blackWin, endReason: "timeout")),
                       "bo wins by timeout")
        XCTAssertEqual(GameEnd.message(record(result: .draw, endReason: "stalemate")),
                       "Stalemate")
        XCTAssertEqual(GameEnd.message(record(result: .draw, endReason: "aborted")),
                       "Abandoned")
        XCTAssertEqual(GameEnd.message(record(result: .draw, endReason: "repetition")),
                       "Draw by repetition")
        XCTAssertEqual(GameEnd.message(record(result: .draw, endReason: "insufficientMaterial")),
                       "Draw — insufficient material")
    }

    func testLegacyRecordsWithoutEndReasonStillSayWhoWon() {
        XCTAssertEqual(GameEnd.message(record(result: .whiteWin)), "amy wins")
        XCTAssertEqual(GameEnd.message(record(result: .blackWin)), "bo wins")
        XCTAssertEqual(GameEnd.message(record(result: .draw)), "Draw")
        XCTAssertNil(GameEnd.message(record(result: .unknown)))
    }

    func testReasonWithoutDeterminableWinnerIsNil() {
        // A result the record can't attribute (e.g. "*") with a win-shaped
        // reason stays silent rather than guessing a winner.
        XCTAssertNil(GameEnd.message(record(result: .unknown, endReason: "checkmate")))
    }
}