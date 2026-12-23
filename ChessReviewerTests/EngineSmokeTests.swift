import XCTest
@testable import ChessReviewer

/// The real engine inside the packaged app. The Stockfish dylibs are loaded
/// by dlopen at runtime, and App Store processing only accepts them
/// framework-wrapped — so the load path must be proven by actually running
/// a search, not by eyeballing the bundle. Unit tests are hosted in the app,
/// so @executable_path resolves exactly as it does in production; if the
/// framework-wrapped candidates are wrong, setFen/analyze throws here.
final class EngineSmokeTests: XCTestCase {
    func testEngineAnalyzesFromTheStartPosition() throws {
        let engine = ChessEngine()
        try engine.setFen(fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1")
        let result = try engine.analyze(limits: SearchLimits(
            depth: 0, movetimeMs: 300, softNodes: 0, hardNodes: 0))
        XCTAssertFalse(result.bestMove.isEmpty,
                       "the engine must return a move — an empty one means the Stockfish dlopen failed")
    }
}