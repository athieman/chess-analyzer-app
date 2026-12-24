import XCTest
@testable import ChessReviewer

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
        XCTAssertEqual(SpeechText.spokenForm(of: "a4"), "eigh 4")
        XCTAssertEqual(SpeechText.spokenForm(of: "h3"), "aitch 3")
        XCTAssertEqual(SpeechText.spokenForm(of: "e4"), "e 4")
        // Check marks no longer defeat the letter-name treatment.
        XCTAssertEqual(SpeechText.spokenForm(of: "a4+"), "eigh 4, check")
        XCTAssertEqual(SpeechText.spokenForm(of: "a4#"), "eigh 4, checkmate")
    }

    func testADestinationIsSpokenAsALetterEverywhere() {
        // The a-file collides with the English article: every destination
        // on the a-file must say "eigh", in piece moves, captures, and
        // promotions alike. Other files already read as letters ("f6").
        XCTAssertEqual(SpeechText.spokenForm(of: "Ba4"), "Bishop to eigh 4")
        XCTAssertEqual(SpeechText.spokenForm(of: "Na3"), "Knight to eigh 3")
        XCTAssertEqual(SpeechText.spokenForm(of: "Ra5+"), "Rook to eigh 5, check")
        XCTAssertEqual(SpeechText.spokenForm(of: "bxa4"), "pawn captures eigh 4")
        XCTAssertEqual(SpeechText.spokenForm(of: "Nxa4"), "Knight captures eigh 4")
        XCTAssertEqual(
            SpeechText.spokenForm(of: "bxa8=Q"),
            "pawn captures eigh 8, promotes to Queen"
        )
        // Non-a destinations are untouched.
        XCTAssertEqual(SpeechText.spokenForm(of: "Nf6"), "Knight to f6")
    }

    func testProseSpokenASquaresAsLetters() {
        XCTAssertEqual(
            SpeechText.convertingSAN(in: "Ba4 pins the knight."),
            "Bishop to eigh 4 pins the knight."
        )
        XCTAssertEqual(
            SpeechText.convertingSAN(in: "bxa4 recovers the pawn."),
            "bee captures eigh 4 recovers the pawn."
        )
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
final class SpeechPhrasesTests: XCTestCase {
    func testPoolsArePopulatedAndRandomPicksComeFromThem() {
        XCTAssertFalse(SpeechPhrases.congratulations.isEmpty)
        XCTAssertFalse(SpeechPhrases.notQuite.isEmpty)
        XCTAssertTrue(SpeechPhrases.congratulations.contains(SpeechPhrases.randomCongratulation()))
        XCTAssertTrue(SpeechPhrases.notQuite.contains(SpeechPhrases.randomNotQuite()))
    }
}
