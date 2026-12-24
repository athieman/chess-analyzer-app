import XCTest
@testable import ChessReviewer

/// Unit tests for the capture walking behind the review screen's captured-
/// pieces row and material chip. Fixtures are hand-built move/FEN chains
/// (fens[i] = position before move i); each is a legal game line.
final class CaptureSummarizerTests: XCTestCase {
    private let start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

    /// 1.e4 d5 2.exd5
    private func simpleCapture() -> ([(uci: String, san: String)], [String]) {
        (
            [("e2e4", "e4"), ("d7d5", "d5"), ("e4d5", "exd5")],
            [
                start,
                "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1",
                "rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 2",
                "rnbqkbnr/ppp1pppp/8/3P4/8/8/PPPP1PPP/RNBQKBNR b KQkq - 0 2",
            ]
        )
    }

    func testSimpleCapture() {
        let (moves, fens) = simpleCapture()
        let info = CaptureSummarizer.summary(moves: moves, fens: fens, ply: 3)
        XCTAssertEqual(info.byWhite, ["p"])
        XCTAssertEqual(info.byBlack, [])
        XCTAssertEqual(info.materialDiff, 1, "black lost the d-pawn")
    }

    /// 1.e4 a6 2.e5 d5 3.exd6 en passant by White.
    func testWhiteEnPassant() {
        let moves: [(uci: String, san: String)] = [
            ("e2e4", "e4"), ("a7a6", "a6"), ("e4e5", "e5"), ("d7d5", "d5"), ("e5d6", "exd6"),
        ]
        let fens = [
            start,
            "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1",
            "rnbqkbnr/pppppppp/p7/8/4P3/8/PPPP1PPP/RNBQKBNR w KQkq a6 0 2",
            "rnbqkbnr/pppppppp/p7/4P3/8/8/PPPP1PPP/RNBQKBNR b KQkq - 0 2",
            "rnbqkbnr/ppp1pppp/p7/3pP3/8/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 3",
            "rnbqkbnr/ppp1pppp/8/3P4/8/8/PPPP1PPP/RNBQKBNR b KQkq - 0 3",
        ]
        let info = CaptureSummarizer.summary(moves: moves, fens: fens, ply: 5)
        XCTAssertEqual(info.byWhite, ["p"], "the en passant pawn is recorded")
        XCTAssertEqual(info.byBlack, [])
        XCTAssertEqual(info.materialDiff, 1)
    }

    /// 1.e4 d5 2.e5 d4 3.c4 dxc3 en passant by Black.
    func testBlackEnPassant() {
        let moves: [(uci: String, san: String)] = [
            ("e2e4", "e4"), ("d7d5", "d5"), ("e4e5", "e5"),
            ("d5d4", "d4"), ("c2c4", "c4"), ("d4c3", "dxc3"),
        ]
        let fens = [
            start,
            "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1",
            "rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 2",
            "rnbqkbnr/ppp1pppp/8/3pP3/8/8/PPPP1PPP/RNBQKBNR b KQkq - 0 2",
            "rnbqkbnr/ppp1pppp/8/4P3/3p4/8/PPPP1PPP/RNBQKBNR w KQkq - 0 3",
            "rnbqkbnr/ppp1pppp/8/4P3/2Pp4/8/PP1PPPPP/RNBQKBNR b KQkq c3 0 3",
            "rnbqkbnr/ppp1pppp/8/4P3/8/2p5/PP1PPPPP/RNBQKBNR w KQkq - 0 4",
        ]
        let info = CaptureSummarizer.summary(moves: moves, fens: fens, ply: 6)
        XCTAssertEqual(info.byBlack, ["P"], "black's en passant capture is recorded")
        XCTAssertEqual(info.byWhite, [])
        XCTAssertEqual(info.materialDiff, -1)
    }

    /// b7xa8=Q: a promotion capture. The chip counts the captured rook
    /// only — the promotion must not inflate it.
    func testPromotionCaptureCountsOnlyTheCapture() {
        let moves: [(uci: String, san: String)] = [("b7a8q", "bxa8=Q")]
        let fens = [
            "r1bqkbnr/1P6/8/8/8/8/8/RNBQKBNR w KQkq - 0 1",
            "Q1bqkbnr/8/8/8/8/8/8/RNBQKBNR w KQkq - 0 2",
        ]
        let info = CaptureSummarizer.summary(moves: moves, fens: fens, ply: 1)
        XCTAssertEqual(info.byWhite, ["r"])
        XCTAssertEqual(info.materialDiff, 5)
    }

    /// The same with a knight promotion and the 5-character UCI form.
    func testKnightPromotionCapture() {
        let moves: [(uci: String, san: String)] = [("b7a8n", "bxa8=N")]
        let fens = [
            "r1bqkbnr/1P6/8/8/8/8/8/RNBQKBNR w KQkq - 0 1",
            "N1bqkbnr/8/8/8/8/8/8/RNBQKBNR w KQkq - 0 2",
        ]
        let info = CaptureSummarizer.summary(moves: moves, fens: fens, ply: 1)
        XCTAssertEqual(info.byWhite, ["r"])
        XCTAssertEqual(info.materialDiff, 5)
    }

    /// A king's diagonal step onto an empty square is not an en passant.
    func testKingStepIsNotACapture() {
        let moves: [(uci: String, san: String)] = [("e4f5", "Kf5")]
        let fens = [
            "4k3/3p4/8/8/4K3/8/8/8 w - - 0 1",
            "4k3/3p4/8/8/5K2/8/8/8 b - - 0 1",
        ]
        let info = CaptureSummarizer.summary(moves: moves, fens: fens, ply: 1)
        XCTAssertEqual(info.byWhite, [])
        XCTAssertEqual(info.byBlack, [])
        XCTAssertEqual(info.materialDiff, 0, "no captures means no chip, even with board material")
    }

    /// 1.e4 d5 2.exd5 Qxd5: both sides capture, balance stays level.
    func testRecapture() {
        let (moves, fens) = simpleCapture()
        let fullMoves = moves + [("d8d5", "Qxd5")]
        let fullFens = fens + [
            "rnb1kbnr/ppp1pppp/8/3q4/8/8/PPPP1PPP/RNBQKBNR w KQkq - 0 3",
        ]
        let info = CaptureSummarizer.summary(moves: fullMoves, fens: fullFens, ply: 4)
        XCTAssertEqual(info.byWhite, ["p"])
        XCTAssertEqual(info.byBlack, ["P"], "the recaptured piece is white's, in white's FEN case")
        XCTAssertEqual(info.materialDiff, 0)
    }

    /// 1.e4 d5 2.exd5 c6 3.dxc6 Nxc6 4.Bc4 e5: several captures at once.
    func testMixedCaptures() {
        let moves: [(uci: String, san: String)] = [
            ("e2e4", "e4"), ("d7d5", "d5"), ("e4d5", "exd5"), ("c7c6", "c6"),
            ("d5c6", "dxc6"), ("b8c6", "Nxc6"), ("f1c4", "Bc4"), ("e7e5", "e5"),
        ]
        let fens = [
            start,
            "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1",
            "rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 2",
            "rnbqkbnr/ppp1pppp/8/3P4/8/8/PPPP1PPP/RNBQKBNR b KQkq - 0 2",
            "rnbqkbnr/pp2pppp/2p5/3P4/8/8/PPPP1PPP/RNBQKBNR w KQkq - 0 3",
            "rnbqkbnr/pp2pppp/2P5/8/8/8/PPPP1PPP/RNBQKBNR b KQkq - 0 3",
            "r1bqkbnr/pp2pppp/2n5/8/8/8/PPPP1PPP/RNBQKBNR w KQkq - 0 4",
            "r1bqkbnr/pp2pppp/2n5/8/2B5/8/PPPP1PPP/RNBQK1NR b KQkq - 0 4",
            "r1bqkbnr/pp3ppp/2n5/8/2B1p3/8/PPPP1PPP/RNBQK1NR w KQkq e6 0 4",
        ]
        let info = CaptureSummarizer.summary(moves: moves, fens: fens, ply: 8)
        XCTAssertEqual(info.byWhite, ["p", "p"])
        XCTAssertEqual(info.byBlack, ["P"])
        XCTAssertEqual(info.materialDiff, 1)
    }

    /// Castling moves the king two squares onto an empty square: never a
    /// capture, and the pawn-only en passant check must not misfire.
    func testCastlingIsNotACapture() {
        let moves: [(uci: String, san: String)] = [("e1g1", "O-O")]
        let fens = [
            "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQK2R w KQkq - 0 1",
            "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQ1RK1 b KQkq - 0 1",
        ]
        let info = CaptureSummarizer.summary(moves: moves, fens: fens, ply: 1)
        XCTAssertEqual(info.byWhite, [])
        XCTAssertEqual(info.byBlack, [])
        XCTAssertEqual(info.materialDiff, 0)
    }

    /// Captures sort highest-value first: one white pawn walks up the
    /// board taking a pawn, then a knight, then a queen.
    func testCapturesSortByValue() {
        let moves: [(uci: String, san: String)] = [
            ("e4d5", "exd5"), ("d5c6", "dxc6"), ("c6b7", "cxb7"),
        ]
        let fens = [
            "4k3/1q6/2n5/3p4/4P3/8/8/4K3 w - - 0 1",
            "4k3/1q6/2n5/3P4/8/8/8/4K3 b - - 0 1",
            "4k3/1q6/2P5/8/8/8/8/4K3 b - - 0 2",
            "4k3/1P6/8/8/8/8/8/4K3 b - - 0 3",
        ]
        let info = CaptureSummarizer.summary(moves: moves, fens: fens, ply: 3)
        XCTAssertEqual(info.byWhite, ["q", "n", "p"], "queen leads, then knight, then pawn")
        XCTAssertEqual(info.materialDiff, 13)
    }

    /// prefixSummaries must agree with summary at every ply — the review
    /// screen indexes the prefix table, so any drift would show stale rows.
    func testPrefixSummariesMatchSummary() {
        let (moves, fens) = simpleCapture()
        let fullMoves = moves + [("d8d5", "Qxd5")]
        let fullFens = fens + [
            "rnb1kbnr/ppp1pppp/8/3q4/8/8/PPPP1PPP/RNBQKBNR w KQkq - 0 3",
        ]
        let prefixes = CaptureSummarizer.prefixSummaries(moves: fullMoves, fens: fullFens)
        XCTAssertEqual(prefixes.count, fullMoves.count + 1, "one entry per ply plus the start")
        for ply in 0...fullMoves.count {
            let direct = CaptureSummarizer.summary(moves: fullMoves, fens: fullFens, ply: ply)
            XCTAssertEqual(prefixes[ply].byWhite, direct.byWhite, "ply \(ply) byWhite")
            XCTAssertEqual(prefixes[ply].byBlack, direct.byBlack, "ply \(ply) byBlack")
            XCTAssertEqual(prefixes[ply].materialDiff, direct.materialDiff, "ply \(ply) diff")
        }
    }

    // MARK: - Position-derived captures (the puzzle screen)

    func testStartPositionHasNoCaptures() {
        let info = CaptureSummarizer.fromPosition(fen: Fen.startpos)
        XCTAssertEqual(info.byWhite, [])
        XCTAssertEqual(info.byBlack, [])
        XCTAssertEqual(info.materialDiff, 0)
    }

    func testMissingPiecesReadAsCaptured() {
        // Start position with black's queen and h8 rook removed, and
        // white's a1 rook and a2 pawn removed. White's strip shows the
        // black pieces it took (q+r); black's shows what it took (r+p);
        // the chip favors white: 14 captured vs 6.
        let fen = "rnb1kbn1/pppppppp/8/8/8/8/1PPPPPPP/1NBQKBNR w KQkq - 0 1"
        let info = CaptureSummarizer.fromPosition(fen: fen)
        XCTAssertEqual(info.byWhite.sorted(), ["q", "r"])
        XCTAssertEqual(info.byBlack.sorted(), ["P", "R"])
        XCTAssertEqual(info.materialDiff, 8)
    }

    func testPromotionReadsAsAMissingPawnNotAnExtraQueen() {
        // Start position with white's a2 pawn gone and a SECOND white queen
        // (the promotion product) on h3. History-free derivation reads the
        // missing pawn as captured by black; the extra queen is not an
        // unaccounted capture — white's strip stays empty.
        let fen = "rnbqkbnr/pppppppp/8/8/7Q/8/1PPPPPPP/RNBQKBNR w KQk - 0 1"
        let info = CaptureSummarizer.fromPosition(fen: fen)
        XCTAssertEqual(info.byWhite, [])      // black is complete
        XCTAssertEqual(info.byBlack, ["P"])   // white's missing pawn
        XCTAssertEqual(info.materialDiff, -1)
    }

    /// Malformed or missing input must never crash the walk — the review
    /// shows whatever was recovered.
    func testToleratesMalformedInput() {
        let moves: [(uci: String, san: String)] = [("e2", "bad"), ("", ""), ("e2e4", "e4")]
        let fens = ["not a fen", start, start]
        let info = CaptureSummarizer.summary(moves: moves, fens: fens, ply: 3)
        XCTAssertEqual(info.byWhite, [])
        XCTAssertEqual(info.materialDiff, 0)
        // Prefix walking tolerates the same input.
        XCTAssertGreaterThanOrEqual(CaptureSummarizer.prefixSummaries(moves: moves, fens: fens).count, 1)
    }
}