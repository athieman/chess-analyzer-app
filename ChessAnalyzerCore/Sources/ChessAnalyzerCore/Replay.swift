import Foundation

/// Minimal FEN reader for board display and side-to-move detection.
public enum Fen {
    public static let startpos = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

    /// Piece placement as a map from square (e.g. "e4") to piece character
    /// (uppercase = white). Returns nil for a malformed board section.
    public static func placement(_ fen: String) -> [String: Character]? {
        let fields = fen.split(separator: " ", maxSplits: 1).map(String.init)
        guard let boardPart = fields.first else { return nil }
        var squares: [String: Character] = [:]
        var rank = 8
        var file = 0
        for c in boardPart {
            switch c {
            case "/":
                rank -= 1
                file = 0
                if rank < 1 { return nil }
            case "1"..."8":
                file += Int(String(c))!
                if file > 8 { return nil }
            default:
                guard file <= 8, rank >= 1 else { return nil }
                let fileChar = Character(UnicodeScalar(UInt8(97 + file)))
                squares["\(fileChar)\(rank)"] = c
                file += 1
            }
        }
        // After the eighth rank field the rank counter still reads 1 (only
        // '/' decrements it) and the file counter has reached 8.
        return rank == 1 && file == 8 ? squares : nil
    }

    /// "w" or "b": side to move. Defaults to white on malformed input.
    public static func sideToMove(_ fen: String) -> String {
        fen.split(separator: " ").dropFirst().first.map(String.init) == "b" ? "b" : "w"
    }
}

/// One legal move as returned by the engine, for replay purposes.
public struct ResolvedMove: Equatable, Sendable {
    public var uci: String
    public var san: String

    public init(uci: String, san: String) {
        self.uci = uci
        self.san = san
    }
}

/// Position operations needed to replay SAN games. Implemented by the app on
/// top of the Hobbes engine; faked in tests.
public protocol MoveResolver: AnyObject {
    /// Load a position.
    func setFen(_ fen: String) throws
    /// All legal moves with UCI and SAN.
    func legalMoves() throws -> [ResolvedMove]
    /// Play a move (UCI). Throws on illegal input.
    func makeMove(uci: String) throws
    /// Current position as FEN.
    func currentFen() throws -> String
}

public struct ReplayResult: Sendable {
    /// UCI moves of the main line, in order.
    public var moves: [String]
    /// Position *before* each move, plus the final position: `fens[i]` is the
    /// position before move `i`, and `fens[count]` is the position after the
    /// last move.
    public var fens: [String]
    /// 1-based ply at which replay failed, if it did.
    public var failedAtPly: Int?
    public var errorMessage: String?

    public var succeeded: Bool { failedAtPly == nil }
}

/// Replay SAN moves into UCI moves + position list using a `MoveResolver`.
public func replaySAN(_ sans: [String], resolver: MoveResolver) -> ReplayResult {
    var moves: [String] = []
    var fens: [String] = []
    do {
        let startFen = try resolver.currentFen()
        fens.append(startFen)
        for (index, san) in sans.enumerated() {
            let target = SAN.normalize(san)
            let legal = try resolver.legalMoves()
            guard let match = legal.first(where: { SAN.normalize($0.san) == target }) else {
                return ReplayResult(
                    moves: moves,
                    fens: fens,
                    failedAtPly: index + 1,
                    errorMessage: "illegal or unrecognized move '\(san)'"
                )
            }
            try resolver.makeMove(uci: match.uci)
            moves.append(match.uci)
            fens.append(try resolver.currentFen())
        }
        return ReplayResult(moves: moves, fens: fens)
    } catch {
        return ReplayResult(
            moves: moves,
            fens: fens,
            failedAtPly: moves.count + 1,
            errorMessage: "\(error)"
        )
    }
}