import XCTest
@testable import ChessAnalyzer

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
