import Foundation

/// Simple material accounting from FEN placements, used for the
/// "brilliant" (sacrifice-like) approximation.
public enum Material {
    /// Standard piece values in centipawns (king = 0).
    public static let values: [Character: Int] = [
        "p": 100, "n": 320, "b": 330, "r": 500, "q": 900, "k": 0,
    ]

    /// Net material of one side (positive = that side is ahead) for a FEN.
    public static func advantage(_ fen: String, forWhite: Bool) -> Int? {
        guard let placement = Fen.placement(fen) else { return nil }
        var total = 0
        for (square, piece) in placement {
            _ = square
            let isWhite = piece.isUppercase
            let value = values[Character(piece.lowercased())] ?? 0
            total += (isWhite == forWhite) ? value : -value
        }
        return total
    }

    /// Material change for the side to move in `before` caused by the move
    /// leading to `after`, measured as the change in material *balance* from
    /// the mover's perspective. A capture counts as a gain even though the
    /// capturer's own material is unchanged (the opponent's drops).
    /// Positive = the mover gained material. nil if either FEN is unparseable.
    public static func deltaForMover(before: String, after: String) -> Int? {
        guard let b = Fen.placement(before), let a = Fen.placement(after) else {
            return nil
        }
        let moverIsWhite = Fen.sideToMove(before) == "w"
        func sum(_ placement: [String: Character], white: Bool) -> Int {
            placement.values.reduce(0) { acc, piece in
                acc + ((piece.isUppercase == white) ? (values[Character(piece.lowercased())] ?? 0) : 0)
            }
        }
        let moverBefore = sum(b, white: moverIsWhite)
        let moverAfter = sum(a, white: moverIsWhite)
        let oppBefore = sum(b, white: !moverIsWhite)
        let oppAfter = sum(a, white: !moverIsWhite)
        return (moverAfter - moverBefore) + (oppBefore - oppAfter)
    }
}