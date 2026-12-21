import XCTest
@testable import ChessAnalyzer

/// Unit tests for the SAN → spoken-form conversions. These phrases were
/// pinned down with the user (letter names for files, "captures" instead
/// of "x", notationally correct lowercase), so they get exact assertions.
final class SpeechTextTests: XCTestCase {
    func testCastling() {
        XCTAssertEqual(SpeechText.spokenForm(of: "O-O"), "short castling")
        XCTAssertEqual(SpeechText.spokenForm(of: "O-O-O"), "long castling")
    }

    func testPieceMoves() {
        XCTAssertEqual(SpeechText.spokenForm(of: "Nf6"), "Knight to f6")
        XCTAssertEqual(SpeechText.spokenForm(of: "Nc3+"), "Knight to c3, check")
        XCTAssertEqual(SpeechText.spokenForm(of: "Bb5"), "Bishop to b5")
    }

    func testPieceCaptures() {
        XCTAssertEqual(SpeechText.spokenForm(of: "Qxf7#"), "Queen captures f7, checkmate")
        XCTAssertEqual(SpeechText.spokenForm(of: "Rxe8"), "Rook captures e8")
        // Capitalized B is the bishop, never a pawn capture.
        XCTAssertEqual(SpeechText.spokenForm(of: "Bxf7"), "Bishop captures f7")
    }

    func testPawnCapturesUseCaptures() {
        XCTAssertEqual(SpeechText.spokenForm(of: "axb5"), "pawn captures b5")
        // Both notational cases read the same way.
        XCTAssertEqual(SpeechText.spokenForm(of: "Axb5"), "pawn captures b5")
        XCTAssertEqual(SpeechText.spokenForm(of: "exd5+"), "pawn captures d5, check")
    }

    func testQuietPawnMovesSayTheFileLetter() {
        // "a4" must not sound like the article "a 4".
        XCTAssertEqual(SpeechText.spokenForm(of: "a4"), "ay 4")
        XCTAssertEqual(SpeechText.spokenForm(of: "h3"), "aitch 3")
        XCTAssertEqual(SpeechText.spokenForm(of: "e4"), "e 4")
    }

    func testPromotions() {
        XCTAssertEqual(SpeechText.spokenForm(of: "e8=Q"), "promotes to Queen on e8")
        XCTAssertEqual(
            SpeechText.spokenForm(of: "axb8=N"),
            "pawn captures b8, promotes to Knight"
        )
    }

    func testConvertingSANInProse() {
        XCTAssertEqual(
            SpeechText.convertingSAN(in: "The best move is Nf3 because it develops."),
            "The best move is Knight to f3 because it develops."
        )
        XCTAssertEqual(
            SpeechText.convertingSAN(in: "Qd3 allows Qxd4, winning a knight."),
            "Queen to d3 allows Queen captures d4, winning a knight."
        )
        // File letters are spoken as letter names inside prose too
        // (notationally correct lowercase in, letter name out).
        XCTAssertEqual(
            SpeechText.convertingSAN(in: "b5 was too costly."),
            "bee 5 was too costly."
        )
    }

    func testConvertingSANLeavesPlainWordsAlone() {
        let text = "White is clearly better and the king is safe."
        XCTAssertEqual(SpeechText.convertingSAN(in: text), text)
    }

    func testConvertingSANDoesNotTouchWordsContainingMoves() {
        // "Axb" inside a longer word must not match.
        let text = "The maximum x-ray matters here."
        XCTAssertEqual(SpeechText.convertingSAN(in: text), text)
    }
}