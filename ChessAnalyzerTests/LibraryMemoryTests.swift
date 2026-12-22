import XCTest
import Darwin
@testable import ChessAnalyzer

/// THROWAWAY diagnostic (delete after use): how much memory does a large
/// downloaded library actually cost? The jetsam question hinges on the
/// app's baseline footprint, which the headless deep-scout repro (no
/// library) cannot show.
final class LibraryMemoryTests: XCTestCase {
    private func footprintMB() -> Double {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return -1 }
        return Double(usage.ru_maxrss) / 1_048_576
    }

    /// A realistic downloaded game: ~130 SAN moves, URL-ish ids.
    private func game(_ i: Int) -> GameRecord {
        GameRecord(
            id: "https://www.chess.com/game/live/\(i)",
            platform: .chesscom,
            url: "https://www.chess.com/game/live/\(i)",
            white: "someplayer\(i)", black: "otherplayer\(i)",
            whiteRating: 1500 + i % 500, blackRating: 1500 + i % 500,
            result: [.whiteWin, .blackWin, .draw][i % 3],
            timeControl: "600+0",
            endTime: Date(timeIntervalSince1970: 1_700_000_000 - Double(i) * 3600),
            pgnMoves: (0..<130).map { ply in
                // Realistic-looking SAN tokens.
                ["e4", "Nf3", "Bc4", "d4", "Qh5", "exd5", "Nc3", "Bb5"][ply % 8]
            },
            endReason: "resigned")
    }

    func testLibraryFootprint() {
        print(String(format: "LIBMEM baseline: %.1f MB", footprintMB()))
        // 35,000 games — roughly the user's gothamchess-scale library.
        var library: [GameRecord] = []
        library.reserveCapacity(35_000)
        for i in 0..<35_000 { library.append(game(i)) }
        print(String(format: "LIBMEM after 35k games: %.1f MB", footprintMB()))
        // Keep it alive so it is not optimized away.
        XCTAssertEqual(library.count, 35_000)
        print(String(format: "LIBMEM final (held): %.1f MB", footprintMB()))
    }
}