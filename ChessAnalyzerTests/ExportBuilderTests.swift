import XCTest
@testable import ChessAnalyzer

final class ExportBuilderTests: XCTestCase {
    private func sampleGame() -> GameRecord {
        GameRecord(
            id: "g1", platform: .chesscom, url: "https://www.chess.com/game/live/1",
            white: "alice", black: "bob", whiteRating: 1500, blackRating: 1600,
            result: .whiteWin, timeControl: "180+2",
            endTime: Date(timeIntervalSince1970: 1_700_000_000),
            pgnMoves: ["e4", "c5", "Nf3", "d6", "d4", "cxd4", "Nxd4", "Nf6", "Nc3"],
            endReason: "resigned")
    }

    func testPgnHasHeadersAndMoves() {
        let pgn = ExportBuilder.pgn(for: sampleGame())
        XCTAssertTrue(pgn.contains("[White \"alice\"]"))
        XCTAssertTrue(pgn.contains("[Black \"bob\"]"))
        XCTAssertTrue(pgn.contains("[WhiteElo \"1500\"]"))
        XCTAssertTrue(pgn.contains("[TimeControl \"180+2\"]"))
        XCTAssertTrue(pgn.contains("[Result \"1-0\"]"))
        XCTAssertTrue(pgn.contains("[Termination \"Resignation\"]"))
        XCTAssertTrue(pgn.contains("1. e4 c5 2. Nf3"))
        XCTAssertTrue(pgn.hasSuffix("1-0\n"), "PGN ends with the result token")
    }

    func testPgnDateUsesDots() {
        let pgn = ExportBuilder.pgn(for: sampleGame())
        // 1,700,000,000 = 2023-11-14 UTC.
        XCTAssertTrue(pgn.contains("[Date \"2023.11.14\"]"), pgn)
    }

    func testCsvEscapesAndAligns() {
        // A comma in the name must be quoted; use a dedicated record so
        // the color matching (exact name equality) stays clean.
        var commaGame = sampleGame()
        commaGame.black = "bob, jr"
        let csv = ExportBuilder.csv(for: [commaGame], username: "alice")
        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 2, "header + one row")
        XCTAssertTrue(lines[0].hasPrefix("Date,White,Black,"))
        // "bob, jr" contains a comma and must be quoted.
        XCTAssertTrue(lines[1].contains("\"bob, jr\""), lines[1])
        XCTAssertTrue(lines[1].contains(",win,white,"), "player-side columns: win as white")
    }

    func testCsvFromBlackSide() {
        let csv = ExportBuilder.csv(for: [sampleGame()], username: "bob")
        XCTAssertTrue(csv.contains(",loss,black,"), csv)
    }

    func testTerminationMapping() {
        XCTAssertEqual(ExportBuilder.terminationText("timeout"), "Time forfeit")
        XCTAssertEqual(ExportBuilder.terminationText("checkmate"), "Checkmate")
        XCTAssertEqual(ExportBuilder.terminationText("unknownReason"), "unknownReason")
    }
}
