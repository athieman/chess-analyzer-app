import XCTest
@testable import ChessReviewer

/// The illegal-move explanations the puzzle screen speaks and shows. Pure
/// board logic: each case is a position plus an attempted move, and the
/// expected sentence names the specific rule that was broken.
final class IllegalMoveExplanationTests: XCTestCase {

    private func reason(_ fen: String, color: String = "w",
                        _ from: String, _ to: String) -> String? {
        // The attempted moves here are all illegal, so an empty legal list
        // is faithful; the nil-on-legal contract is covered separately.
        IllegalMoveExplanation.reason(
            fen: fen, moverColor: color, from: from, to: to, legalUCIs: [])
    }

    func testKingInCheckMoveDoesNotResolveIt() {
        // White Ke1 is in check from the queen on e2; a rook move cannot
        // capture an adjacent checker.
        let r = reason("4k3/8/8/8/8/8/4q3/R3K3 w - - 0 1", "a1", "a5")
        XCTAssertEqual(r, "Your king is in check — that move doesn't get you out of it.")
    }

    func testKingCannotMoveIntoCheck() {
        // Ke1→f1 steps onto the f-file the black queen on f6 owns.
        let r = reason("7k/8/5Q2/8/8/8/8/4K3 w - - 0 1", "e1", "f1")
        XCTAssertEqual(r, "The king can't move into check.")
    }

    func testPinnedPieceCannotStepOffThePinLine() {
        // White Re2 sits between the black rook on e8 and the white king
        // on e1: pinned along the e-file.
        let r = reason("k7/4r3/8/8/8/8/4R3/4K3 w - - 0 1", "e2", "d2")
        XCTAssertEqual(r, "That rook is pinned to your king.")
    }

    func testKnightGeometry() {
        // b1→b3 is a straight two-step: not an L. (d1 would answer with
        // the own-piece rule instead — the queen lives there.)
        let r = reason(Fen.startpos, "b1", "b3")
        XCTAssertEqual(r, "Knights move in an L-shape.")
    }

    func testCannotMoveOntoOwnPiece() {
        let r = reason("4k3/8/8/8/8/8/4P3/4KR2 w - - 0 1", "f1", "e1")
        XCTAssertEqual(r, "You can't move onto your own king.")
    }

    func testPawnDiagonalToEmptySquare() {
        let r = reason("4k3/8/8/8/8/8/4P3/4K3 w - - 0 1", "e2", "d3")
        XCTAssertEqual(r, "A pawn captures diagonally — there's nothing to capture there.")
    }

    func testPawnDoubleStepBlocked() {
        let r = reason("4k3/8/8/8/8/4P3/4P3/4K3 w - - 0 1", "e2", "e4")
        XCTAssertEqual(r, "That pawn's path is blocked.")
    }

    func testSliderPathBlocked() {
        // The a2 pawn wallblocks the a1 rook.
        let r = reason(Fen.startpos, "a1", "a3")
        XCTAssertEqual(r, "The rook's path is blocked.")
    }

    func testSliderWrongGeometry() {
        let r = reason("4k3/8/8/8/8/8/8/R3K3 w - - 0 1", "a1", "e5")
        XCTAssertEqual(r, "A rook can't move to that square.")
    }

    func testCastlingAttemptGetsItsOwnMessage() {
        // e1→g1 is a castling attempt, not a king step.
        let r = reason(Fen.startpos, "e1", "g1")
        XCTAssertEqual(r, "Castling isn't available right now.")
    }

    func testKingsCannotStandAdjacent() {
        // White Ke3→d4 would step right next to the black king on d5.
        let r = reason("8/8/8/3k4/8/4K3/8/8 w - - 0 1", "e3", "d4")
        XCTAssertEqual(r, "Kings can't stand next to each other.")
    }

    func testOpponentsPieceCannotBeMoved() {
        let r = reason(Fen.startpos, "e7", "e5")
        XCTAssertEqual(r, "You can only move your own pieces.")
    }

    func testEmptySquareHasNoPieceToMove() {
        let r = reason(Fen.startpos, "e4", "e5")
        XCTAssertEqual(r, "There's no piece there to move.")
    }

    func testLegalMoveHasNoReason() {
        // The contract: a legal move yields nil, whatever the position.
        XCTAssertNil(IllegalMoveExplanation.reason(
            fen: Fen.startpos, moverColor: "w", from: "e2", to: "e4",
            legalUCIs: ["e2e4"]))
    }

    func testBlackPerspectiveIsMirrored() {
        // The mirror of the white pin: black Re7 between the white rook
        // on e2 and the black king on e8.
        let r = reason("4k3/4r3/8/8/8/8/4R3/K7 b - - 0 1", color: "b", "e7", "d7")
        XCTAssertEqual(r, "That rook is pinned to your king.")
    }

    // MARK: - Illegality classification (mis-tap vs. teachable move)

    func testGeometryViolationIsClassifiedAsMisTap() {
        // A knight on b1 tapping h5: no knight could ever get there. The
        // puzzle screen must treat this as a deselect, not a lesson.
        let result = IllegalMoveExplanation.classify(
            fen: Fen.startpos, moverColor: "w", from: "b1", to: "h5", legalUCIs: [])
        guard case .geometry = result else {
            return XCTFail("expected .geometry, got \(result)")
        }
    }

    func testPseudoLegalButIllegalIsClassifiedAsRule() {
        // White queen e2, black king e8, white pawn e5 blocking the file:
        // the queen CANNOT legally reach e8 (blocked), but the shape is
        // pseudo-legal... use a pin instead: white Nb1... simplest true
        // case: king steps next to the enemy king (adjacency, pseudo-legal
        // shape, forbidden rule).
        let fen = "8/8/8/8/8/5k2/8/4K3 w - - 0 1"
        let result = IllegalMoveExplanation.classify(
            fen: fen, moverColor: "w", from: "e1", to: "e2", legalUCIs: [])
        guard case .rule = result else {
            return XCTFail("expected .rule, got \(result)")
        }
    }

    func testLegalMoveClassifiesAsLegal() {
        let result = IllegalMoveExplanation.classify(
            fen: Fen.startpos, moverColor: "w", from: "e2", to: "e4",
            legalUCIs: ["e2e4"])
        guard case .legal = result else {
            return XCTFail("expected .legal, got \(result)")
        }
    }

    // MARK: - Check detection (the sound layer's question)

    func testStartposIsNotCheck() {
        XCTAssertFalse(IllegalMoveExplanation.isKingInCheck(fen: Fen.startpos))
    }

    func testUnblockedFileIsCheck() {
        // White queen e3 eyes the black king on e8 down an empty e-file.
        XCTAssertTrue(IllegalMoveExplanation.isKingInCheck(
            fen: "4k3/8/8/8/8/8/4Q3/4K3 b - - 0 1"))
    }

    func testCheckmateCountsAsCheck() {
        // Scholar's mate landed: Qf7 attacks the black king on e8. Mate is
        // still check — the sound layer cannot tell the difference and
        // should not have to.
        XCTAssertTrue(IllegalMoveExplanation.isKingInCheck(
            fen: "rnb1kbnr/pppp1Qpp/8/8/8/8/PPPP1PPP/RNB1KBNR b KQkq - 0 1"))
    }

    func testBlockedSliderIsNotCheck() {
        // Same idea as the file test, but a white pawn on e5 stands between
        // the queen and the king: attacked squares are not checked squares.
        XCTAssertFalse(IllegalMoveExplanation.isKingInCheck(
            fen: "4k3/8/8/8/8/4P3/4Q3/4K3 b - - 0 1"))
    }
}