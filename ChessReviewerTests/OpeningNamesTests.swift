import XCTest
@testable import ChessReviewer

final class OpeningNamesTests: XCTestCase {
    func testDeepNamesBeatFamilies() {
        // The specific family wins over the generic Open Game.
        XCTAssertEqual(
            OpeningNames.name(forMoves: ["e4", "e5", "Nf3", "Nc6", "Bb5", "a6"]),
            "Ruy López")
        XCTAssertEqual(
            OpeningNames.name(forMoves: ["e4", "e5", "Nf3", "Nc6", "Bc4"]),
            "Italian Game")
    }

    func testTwoMoveNames() {
        XCTAssertEqual(OpeningNames.name(forMoves: ["e4", "c5"]), "Sicilian Defense")
        XCTAssertEqual(OpeningNames.name(forMoves: ["d4", "d5", "c4", "e6"]), "Queen's Gambit Declined")
        XCTAssertEqual(OpeningNames.name(forMoves: ["c4"]), "English Opening")
    }

    func testCaseAndMarksAreNormalized() {
        // Display code capitalizes pawn moves; names must still match.
        XCTAssertEqual(OpeningNames.name(forMoves: ["E4", "C5", "Nf3+", "!"]), "Sicilian Defense")
    }

    func testUnrecognizedReturnsNil() {
        XCTAssertNil(OpeningNames.name(forMoves: ["a3", "h6", "b4"]))
        XCTAssertNil(OpeningNames.name(forMoves: []))
    }

    func testFamilyKeyGroupsSharedOpenings() {
        let a = OpeningNames.familyKey(forMoves: ["e4", "c5", "Nf3", "d6", "d4"])
        let b = OpeningNames.familyKey(forMoves: ["e4", "c5", "Nf3", "d6", "c4"])
        XCTAssertEqual(a, b, "first four moves group together")
        XCTAssertEqual(OpeningNames.familyKey(forMoves: ["e4", "c5"]), "e4 c5")
    }

    func testDisplayTextHasMoveNumbers() {
        XCTAssertEqual(
            OpeningNames.displayText(forMoves: ["e4", "c5", "Nf3"]),
            "1.e4 c5 2.Nf3")
    }
}

final class PlayerOpeningTests: XCTestCase {
    func testWhiteGamesKeepTheClassicalNames() {
        let white = OpeningNames.playerOpening(
            moves: ["e4", "e5", "Nf3", "Nc6", "Bb5"], color: "w")
        XCTAssertEqual(white.title, "Ruy López")
        XCTAssertEqual(white.key, "Ruy López")

        let unnamed = OpeningNames.playerOpening(moves: ["a3", "h6", "b4"], color: "w")
        XCTAssertEqual(unnamed.key, "moves:a3 h6 b4")
    }

    func testBlackGamesClassifyByThePlayersOwnMove() {
        // The opponent's 1.e4 must not name the row; the player's ...c5 does.
        let sicilian = OpeningNames.playerOpening(
            moves: ["e4", "c5", "Nf3", "d6"], color: "b")
        XCTAssertEqual(sicilian.title, "Sicilian Defense as Black")
        XCTAssertTrue(sicilian.key.hasPrefix("b:"))
    }

    func testBlackNamedRepliesCoverCommonFirstMoves() {
        for (move, name) in [("e6", "French Defense"), ("c6", "Caro-Kann Defense"),
                             ("f5", "Dutch Defense"), ("g6", "Modern Defense"),
                             ("d6", "Pirc Defense"),
                             // Broad central replies get their dominant
                             // family's name instead of a bare "1...e5".
                             ("e5", "Open Game"), ("d5", "Closed Game")] {
            let result = OpeningNames.playerOpening(moves: ["e4", move, "Nf3"], color: "b")
            XCTAssertEqual(result.title, name + " as Black", "black move \(move)")
        }
    }

    func testBlackUnnamedRepliesUseMoveNotation() {
        let knight = OpeningNames.playerOpening(
            moves: ["d4", "Nf6", "c4", "e6"], color: "b")
        XCTAssertEqual(knight.title, "1...Nf6")
        // Grouping stops at the first Black move: the same ...Nf6 against
        // a different White opening lands in the same row.
        let other = OpeningNames.playerOpening(
            moves: ["c4", "Nf6", "d4", "Nf6"], color: "b")
        XCTAssertEqual(knight.key, other.key)
    }

    func testPlayingAndFacingAnOpeningStaySeparate() {
        // Same opening name, different color: different rows, so the W/D/L
        // never mixes "I played it" with "I faced it".
        let asWhite = OpeningNames.playerOpening(moves: ["e4", "c5"], color: "w")
        let asBlack = OpeningNames.playerOpening(moves: ["e4", "c5"], color: "b")
        XCTAssertNotEqual(asWhite.key, asBlack.key)
        XCTAssertEqual(asWhite.title, "Sicilian Defense")
        XCTAssertEqual(asBlack.title, "Sicilian Defense as Black")
    }

    func testUnknownColorFallsBackToWhite() {
        let result = OpeningNames.playerOpening(moves: ["e4", "e5"], color: "")
        XCTAssertEqual(result.title, "Open Game")
    }
}
