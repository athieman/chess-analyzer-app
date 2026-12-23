import XCTest
@testable import ChessReviewer

/// PGN file import: the multi-game splitter, header mapping, and stable ids.
final class PGNFileImportTests: XCTestCase {
    private let twoGamePGN = """
    [Event "rated blitz game"]
    [Site "https://lichess.org/abc"]
    [White "alice"]
    [Black "bob"]
    [Result "1-0"]
    [UTCDate "2024.03.01"]
    [UTCTime "12:33:21"]

    1. e4 e5 2. Nf3 1-0

    [Event "casual game"]
    [White "carol"]
    [Black "dave"]
    [Result "1/2-1/2"]

    1. d4 d5 2. c4 1/2-1/2
    """

    func testSplitGamesSeparatesAtTagSectionsAfterMoves() {
        let blocks = PGNFileImport.splitGames(twoGamePGN)
        XCTAssertEqual(blocks.count, 2)
        XCTAssertTrue(blocks[0].contains("alice"))
        XCTAssertTrue(blocks[1].contains("carol"))
    }

    func testSingleGameDocumentIsOneBlock() {
        let single = """
        [White "alice"]
        [Black "bob"]
        [Result "0-1"]

        1. e4 e5 0-1
        """
        XCTAssertEqual(PGNFileImport.splitGames(single).count, 1)
    }

    func testRecordsMapHeadersAndMoves() {
        let records = PGNFileImport.records(fromText: twoGamePGN, sourceName: "My Games.PGN")
        XCTAssertEqual(records.count, 2)

        let first = records[0]
        XCTAssertEqual(first.platform, .imported)
        XCTAssertEqual(first.white, "alice")
        XCTAssertEqual(first.black, "bob")
        XCTAssertEqual(first.result, .whiteWin)
        XCTAssertEqual(first.pgnMoves, ["e4", "e5", "Nf3"])
        XCTAssertEqual(first.endTime, PGNFileImport.date(fromHeaders: [
            "UTCDate": "2024.03.01", "UTCTime": "12:33:21"]))

        let second = records[1]
        XCTAssertEqual(second.white, "carol")
        XCTAssertEqual(second.result, .draw)
        XCTAssertEqual(second.pgnMoves, ["d4", "d5", "c4"])
    }

    func testIdsAreStableAcrossReImports() {
        let a = PGNFileImport.records(fromText: twoGamePGN, sourceName: "file")
        let b = PGNFileImport.records(fromText: twoGamePGN, sourceName: "file")
        XCTAssertEqual(a.map(\.id), b.map(\.id),
                       "re-importing the same content must reuse ids (replace, not duplicate)")
        XCTAssertNotEqual(a[0].id, a[1].id)
    }

    func testResultHeaderMapping() {
        XCTAssertEqual(PGNFileImport.result(fromResultHeader: "1-0"), .whiteWin)
        XCTAssertEqual(PGNFileImport.result(fromResultHeader: "0-1"), .blackWin)
        XCTAssertEqual(PGNFileImport.result(fromResultHeader: "1/2-1/2"), .draw)
        XCTAssertEqual(PGNFileImport.result(fromResultHeader: "*"), .unknown)
        XCTAssertEqual(PGNFileImport.result(fromResultHeader: nil), .unknown)
    }

    func testFenHeaderBecomesStartFen() {
        let chess960 = """
        [White "alice"]
        [Black "bob"]
        [Result "1-0"]
        [FEN "rnbbqrkn/pppppppp/8/8/8/8/PPPPPPPP/RNBBQKRN w KQkq - 0 1"]

        1. d4 d5 1-0
        """
        let records = PGNFileImport.records(fromText: chess960, sourceName: "960")
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].startFen,
                       "rnbbqrkn/pppppppp/8/8/8/8/PPPPPPPP/RNBBQKRN w KQkq - 0 1")
    }

    func testStableHashIsDeterministicAndSanitised() {
        XCTAssertEqual(PGNFileImport.stableHash("abc"), PGNFileImport.stableHash("abc"))
        XCTAssertNotEqual(PGNFileImport.stableHash("abc"), PGNFileImport.stableHash("abd"))
        XCTAssertEqual(PGNFileImport.slug("My Games.PGN"), "my-games-pgn")
    }

    func testMovelessGamesAreSkipped() {
        let headersOnly = """
        [White "alice"]
        [Black "bob"]

        """
        XCTAssertTrue(PGNFileImport.records(fromText: headersOnly, sourceName: "x").isEmpty)
    }
}