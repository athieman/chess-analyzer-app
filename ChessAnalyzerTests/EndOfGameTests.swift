import XCTest
@testable import ChessAnalyzer

/// End-of-game strings: the spoken verdict ("You win by resignation.") and
/// the on-screen description ("bob resigned"). Both were pinned down with
/// the user phrase by phrase, so they get exact assertions. The reason keys
/// are the normalized values both services store ("agreement", not the
/// platforms' "agreed") — a mismatch here once left agreement draws unsaid.
final class EndOfGameTests: XCTestCase {
    private func game(result: GameResult, endReason: String?) -> GameRecord {
        GameRecord(
            id: "test", platform: .chesscom, white: "alice", black: "bob",
            result: result, endTime: Date(timeIntervalSince1970: 1_700_000_000),
            pgnMoves: [], endReason: endReason)
    }

    // MARK: Spoken verdicts

    func testWinAndLossByDecisiveReasons() {
        // The user's exact list of spoken endings, each side checked.
        XCTAssertEqual(
            Formatting.endOfGameSpeech(result: .whiteWin, endReason: "checkmate", playerColor: "w"),
            "You win by checkmate.")
        XCTAssertEqual(
            Formatting.endOfGameSpeech(result: .blackWin, endReason: "checkmate", playerColor: "w"),
            "You lose by checkmate.")
        XCTAssertEqual(
            Formatting.endOfGameSpeech(result: .blackWin, endReason: "resigned", playerColor: "b"),
            "You win by resignation.")
        XCTAssertEqual(
            Formatting.endOfGameSpeech(result: .blackWin, endReason: "resigned", playerColor: "w"),
            "You lose by resignation.")
        XCTAssertEqual(
            Formatting.endOfGameSpeech(result: .whiteWin, endReason: "timeout", playerColor: "w"),
            "You win by timeout.")
        XCTAssertEqual(
            Formatting.endOfGameSpeech(result: .blackWin, endReason: "abandoned", playerColor: "b"),
            "You win by abandonment.")
        XCTAssertEqual(
            Formatting.endOfGameSpeech(result: .whiteWin, endReason: "abandoned", playerColor: "b"),
            "You lose by abandonment.")
    }

    func testStalemateAndDraws() {
        XCTAssertEqual(
            Formatting.endOfGameSpeech(result: .draw, endReason: "stalemate", playerColor: "w"),
            "Stalemate.", "Stalemate does not depend on whose game it is")
        XCTAssertEqual(
            Formatting.endOfGameSpeech(result: .draw, endReason: "agreement", playerColor: "b"),
            "Draw by agreement.", "The stored key is 'agreement', not the platforms' 'agreed'")
        XCTAssertEqual(
            Formatting.endOfGameSpeech(result: .draw, endReason: "repetition", playerColor: "w"),
            "Draw by repetition.")
        XCTAssertEqual(
            Formatting.endOfGameSpeech(result: .draw, endReason: "insufficientMaterial", playerColor: "w"),
            "Draw — insufficient material.")
        XCTAssertEqual(
            Formatting.endOfGameSpeech(result: .draw, endReason: "fiftyMoves", playerColor: "w"),
            "Draw by the 50-move rule.")
    }

    func testVariantEndings() {
        XCTAssertEqual(
            Formatting.endOfGameSpeech(result: .whiteWin, endReason: "kingOfTheHill", playerColor: "w"),
            "You win by King of the Hill.")
        XCTAssertEqual(
            Formatting.endOfGameSpeech(result: .blackWin, endReason: "threeCheck", playerColor: "w"),
            "You lose by three-check.")
    }

    func testRecordsWithoutEndReason() {
        // Games stored before end reasons existed still get announced.
        XCTAssertEqual(
            Formatting.endOfGameSpeech(result: .whiteWin, endReason: nil, playerColor: "w"),
            "You win.")
        XCTAssertEqual(
            Formatting.endOfGameSpeech(result: .blackWin, endReason: nil, playerColor: "w"),
            "You lose.")
        XCTAssertEqual(
            Formatting.endOfGameSpeech(result: .draw, endReason: nil, playerColor: "w"),
            "Draw.")
    }

    func testUnknownSituationsStaySilent() {
        // A win/loss reason with no recorded result says nothing rather
        // than guessing a winner.
        XCTAssertNil(
            Formatting.endOfGameSpeech(result: .unknown, endReason: "checkmate", playerColor: "w"))
        // An unrecognized reason never invents wording.
        XCTAssertNil(
            Formatting.endOfGameSpeech(result: .whiteWin, endReason: "quantumDecoherence", playerColor: "w"))
    }

    // MARK: On-screen descriptions

    func testEndDescriptions() {
        XCTAssertEqual(Formatting.endDescription(game(result: .whiteWin, endReason: "checkmate")), "Checkmate")
        XCTAssertEqual(Formatting.endDescription(game(result: .whiteWin, endReason: "resigned")), "bob resigned")
        XCTAssertEqual(Formatting.endDescription(game(result: .blackWin, endReason: "resigned")), "alice resigned")
        XCTAssertEqual(Formatting.endDescription(game(result: .whiteWin, endReason: "timeout")), "alice won on time")
        XCTAssertEqual(Formatting.endDescription(game(result: .blackWin, endReason: "abandoned")), "alice abandoned the game")
        XCTAssertEqual(Formatting.endDescription(game(result: .draw, endReason: "aborted")), "Game aborted — no result")
        XCTAssertEqual(Formatting.endDescription(game(result: .draw, endReason: "stalemate")), "Draw — stalemate")
        XCTAssertEqual(Formatting.endDescription(game(result: .draw, endReason: "agreement")), "Draw by agreement")
    }

    func testEndDescriptionWithoutReason() {
        XCTAssertNil(Formatting.endDescription(game(result: .whiteWin, endReason: nil)))
    }
}

/// The illegal-move explanation family ("b6 is illegal because the king is
/// in check."), exercised through the UniFFI boundary so the bindings,
/// engine initialization, and strings are verified together in the app
/// host. The engine's Rust suite asserts the same strings natively.
final class IllegalMoveReasonTests: XCTestCase {
    func testLegalMoveHasNoReason() {
        let start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        XCTAssertNil(illegalMoveReason(fen: start, from: "e2", to: "e4"))
    }

    func testWrongSideToMove() {
        let start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR b KQkq - 0 1"
        XCTAssertEqual(illegalMoveReason(fen: start, from: "e2", to: "e4"), "It's Black's move.")
    }

    func testPieceCannotMoveThatWay() {
        // An open board so geometry is the only obstacle: a rook cannot
        // travel a1 to h5 in one move at all.
        let fen = "4k3/8/8/8/8/8/8/R3K3 w - - 0 1"
        XCTAssertEqual(illegalMoveReason(fen: fen, from: "a1", to: "h5"), "The rook can't move to h5.")
    }

    func testKingInCheck() {
        // White Ke1 is in check from the e8 rook; Rg1-g5 is a legal rook
        // move that neither blocks nor captures, so the king is the reason.
        // (Black needs a king of its own or the FEN is rejected outright.)
        let fen = "4r2k/8/8/8/8/8/8/4K1R1 w - - 0 1"
        XCTAssertEqual(
            illegalMoveReason(fen: fen, from: "g1", to: "g5"),
            "g5 is illegal because the king is in check.")
    }

    func testPinnedPiece() {
        // Kh1 with Rh3 down the h-file in front of the h8 queen: the rook
        // is pinned, and moving it off the file exposes the king.
        let fen = "6kq/8/8/8/8/7R/8/7K w - - 0 1"
        XCTAssertEqual(
            illegalMoveReason(fen: fen, from: "h3", to: "a3"),
            "The rook is pinned — a3 would leave the king in check.")
    }

    func testEmptySquareAndGarbageHaveNoReason() {
        let start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        // Nothing stands on e5, so the UI never gets a reason.
        XCTAssertNil(illegalMoveReason(fen: start, from: "e5", to: "e6"))
        // Malformed squares: nil rather than a crash.
        XCTAssertNil(illegalMoveReason(fen: start, from: "e", to: "e4"))
    }
}
