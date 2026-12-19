import XCTest
@testable import ChessAnalyzerCore

/// A tiny fake position graph that supports SAN replay without a chess
/// engine: positions are keyed by opaque strings, each with a legal-move list
/// and a map from UCI move to the next position.
final class FakeResolver: MoveResolver {
    /// position -> legal moves
    var positions: [String: [ResolvedMove]] = [:]
    /// (position, uci) -> next position
    var transitions: [String: [String: String]] = [:]
    var current: String

    init(start: String) {
        current = start
    }

    func setFen(_ fen: String) throws { current = fen }
    func currentFen() throws -> String { current }

    func legalMoves() throws -> [ResolvedMove] {
        positions[current] ?? []
    }

    func makeMove(uci: String) throws {
        guard let next = transitions[current]?[uci],
              positions[current]?.contains(where: { $0.uci == uci }) == true else {
            throw NSError(domain: "fake", code: 1)
        }
        current = next
    }
}

final class ReplayTests: XCTestCase {
    func testReplaysSANToUCI() {
        let pos1 = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        let pos2 = "after-e2e4"
        let pos3 = "after-d4"
        let resolver = FakeResolver(start: pos1)
        resolver.positions[pos1] = [
            ResolvedMove(uci: "e2e4", san: "e4"),
            ResolvedMove(uci: "d2d4", san: "d4"),
        ]
        resolver.transitions[pos1] = ["e2e4": pos2]
        resolver.positions[pos2] = [ResolvedMove(uci: "d2d4", san: "d4")]
        resolver.transitions[pos2] = ["d2d4": pos3]
        resolver.positions[pos3] = []

        let result = replaySAN(["e4", "d4"], resolver: resolver)
        guard result.succeeded else {
            return XCTFail("replay failed: \(result.errorMessage ?? "?")")
        }
        XCTAssertEqual(result.moves, ["e2e4", "d2d4"])
        XCTAssertEqual(result.fens.count, 3)
        XCTAssertEqual(result.fens[0], pos1)
        XCTAssertEqual(result.fens[2], pos3)
    }

    func testReplayMatchesWithAnnotationsAndPromotionForms() {
        let resolver = FakeResolver(start: "p1")
        resolver.positions["p1"] = [
            ResolvedMove(uci: "e7e8q", san: "e8=Q+"),
            ResolvedMove(uci: "a1a2", san: "Ra2"),
        ]
        resolver.transitions["p1"] = ["e7e8q": "p2"]
        resolver.positions["p2"] = []

        // PGN forms: "e8(Q)" and "e8=Q+" must both match the engine's "e8=Q".
        let result = replaySAN(["e8(Q)"], resolver: resolver)
        guard result.succeeded else {
            return XCTFail("replay failed: \(result.errorMessage ?? "?")")
        }
        XCTAssertEqual(result.moves, ["e7e8q"])
    }

    func testReplayStopsAtIllegalMove() {
        let resolver = FakeResolver(start: "p1")
        resolver.positions["p1"] = [ResolvedMove(uci: "e2e4", san: "e4")]
        resolver.transitions["p1"] = ["e2e4": "p2"]
        resolver.positions["p2"] = []

        let result = replaySAN(["e4", "e5"], resolver: resolver)
        XCTAssertFalse(result.succeeded)
        XCTAssertEqual(result.failedAtPly, 2)
        XCTAssertEqual(result.moves, ["e2e4"])
    }
}