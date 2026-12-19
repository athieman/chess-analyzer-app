import XCTest
@testable import ChessAnalyzerCore

final class PGNTests: XCTestCase {
    func testParsesHeadersAndMoves() {
        let pgn = """
        [Event "?"]
        [White "alice"]
        [Black "bob"]
        [Result "1-0"]

        1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 1-0
        """
        let doc = PGN.parse(pgn)
        XCTAssertEqual(doc.headers["White"], "alice")
        XCTAssertEqual(doc.headers["Result"], "1-0")
        XCTAssertEqual(doc.moves, ["e4", "e5", "Nf3", "Nc6", "Bb5", "a6"])
    }

    func testStripsCommentsVariationsAndNAGs() {
        let pgn = """
        1. d4 {[%eval 0.21]} d5 (1... Nf6 2. c4) 2. c4 $1 e6 3. Nc3 Bb4{Good} 1/2-1/2
        """
        let doc = PGN.parse(pgn)
        XCTAssertEqual(doc.moves, ["d4", "d5", "c4", "e6", "Nc3", "Bb4"])
    }

    func testChessComStylePGNWithEvalComments() {
        // chess.com archive PGNs carry [%eval ...] and [%clk ...] comments and
        // no header block at all.
        let pgn = "1. e4 {[%clk 0:02:59.5] [%eval 0.2]} e5 {[%clk 0:02:58.0] [%eval 0.3]} 2. Nf3 {[%eval 0.2]} Nc6 1-0"
        let doc = PGN.parse(pgn)
        XCTAssertEqual(doc.moves, ["e4", "e5", "Nf3", "Nc6"])
    }

    func testCheckMateAndSpecialMoves() {
        let pgn = "1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6?? 4. Qxf7# 1-0"
        let doc = PGN.parse(pgn)
        XCTAssertEqual(doc.moves, ["e4", "e5", "Qh5", "Nc6", "Bc4", "Nf6", "Qxf7#"])
    }

    func testPromotionNotations() {
        let doc1 = PGN.parse("1. e4 d5 2. exd5 c6 3. dxc6 Bf5 4. cxb7 Na6 5. bxa8=Q")
        XCTAssertEqual(doc1.moves.last, "bxa8=Q")
        let doc2 = PGN.parse("1. e4 d5 2. exd5 c6 3. dxc6 Bf5 4. cxb7 Na6 5. bxa8(Q)")
        XCTAssertEqual(doc2.moves.last, "bxa8=Q")
    }

    func testSANNormalization() {
        XCTAssertEqual(SAN.normalize("Qxf7#"), "Qxf7")
        XCTAssertEqual(SAN.normalize("e8=Q+"), "e8=Q")
        XCTAssertEqual(SAN.normalize("e8(Q)"), "e8=Q")
        XCTAssertEqual(SAN.normalize("Nf3"), "Nf3")
    }
}