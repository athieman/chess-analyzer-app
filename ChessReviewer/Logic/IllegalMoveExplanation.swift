import Foundation

/// Why a move the player attempted is illegal, in one short sentence.
///
/// Pure board logic — no engine, no UI: the position, the mover's color,
/// and the legal-move list are enough, which keeps it unit-testable and
/// lets the puzzle screen answer an illegal tap or drop instantly. The
/// explanation names the most specific rule that was broken; the last
/// resort is a generic "would leave your king in check".
enum IllegalMoveExplanation {

    /// How illegal the attempted move is, for callers that must decide
    /// whether to explain at all:
    ///   - `.legal`: nothing to say;
    ///   - `.geometry`: no piece of this kind could ever reach `to` — a
    ///     mis-tap, not an attempted move; the UI should treat it as a
    ///     deselect and stay silent;
    ///   - `.rule(reason)`: the shape is pseudo-legal but a rule forbids
    ///     it (own piece, geometry-legal but check/pin/castling) — the
    ///     instructive case worth explaining.
    enum Illegality {
        case legal
        case geometry
        case rule(String)
    }

    /// Classify `from`→`to` without producing prose, so the puzzle screen
    /// can distinguish "player mis-tapped; deselect quietly" from "player
    /// attempted a move the rules forbid; explain it."
    static func classify(fen: String, moverColor: String, from: String, to: String,
                         legalUCIs: [String]) -> Illegality {
        guard let placement = Fen.placement(fen) else { return .legal }
        if legalUCIs.contains(where: { $0.hasPrefix(from + to) }) { return .legal }
        guard let piece = placement[from], let fromXY = coords(from), let toXY = coords(to) else {
            return .rule("There's no piece there to move.")
        }
        let moverIsWhite = piece.isUppercase
        guard moverIsWhite == (moverColor.lowercased() == "w") else {
            return .rule("You can only move your own pieces.")
        }
        let opponentIsWhite = !moverIsWhite
        let df = toXY.file - fromXY.file
        let dr = toXY.rank - fromXY.rank
        let kind = Character(piece.lowercased())

        if kind == "k", abs(df) == 2 {
            return .rule("Castling isn't available right now.")
        }
        if let target = placement[to], target.isUppercase == moverIsWhite {
            return .rule("You can't move onto your own \(pieceName(target)).")
        }
        // Geometry first: a mis-tap reads as a deselect, not a question.
        if geometryViolation(kind: kind, moverIsWhite: moverIsWhite,
                             from: fromXY, to: toXY, df: df, dr: dr,
                             placement: placement) != nil {
            return .geometry
        }
        // Pseudo-legal but forbidden: king safety is the only remaining
        // explainer, and it is the case worth teaching.
        let kingSquare = placement.first {
            $0.value.lowercased() == "k" && $0.value.isUppercase == moverIsWhite
        }?.key
        if kind == "k" {
            let enemyKing = placement.first {
                $0.value.lowercased() == "k" && $0.value.isUppercase != moverIsWhite
            }?.key
            if let enemyKing, isAdjacent(enemyKing, to) {
                return .rule("Kings can't stand next to each other.")
            }
            return .rule("The king can't move into check.")
        }
        if let kingSquare, isAttacked(kingSquare, byWhite: opponentIsWhite, placement: placement) {
            return .rule("Your king is in check — that move doesn't get you out of it.")
        }
        if let kingSquare,
           isPinned(kingSquare: kingSquare, pieceSquare: from, moverIsWhite: moverIsWhite,
                    placement: placement) {
            return .rule("That \(pieceName(piece)) is pinned to your king.")
        }
        return .rule("That move would leave your king in check.")
    }

    /// The reason `from`→`to` is illegal for `moverColor` in `fen`, or nil
    /// when the move is legal (a move starting with `from`+`to` appears in
    /// `legalUCIs`).
    static func reason(fen: String, moverColor: String, from: String, to: String,
                       legalUCIs: [String]) -> String? {
        guard let placement = Fen.placement(fen) else { return nil }
        if legalUCIs.contains(where: { $0.hasPrefix(from + to) }) { return nil }
        guard let piece = placement[from], let fromXY = coords(from), let toXY = coords(to) else {
            return "There's no piece there to move."
        }
        let moverIsWhite = piece.isUppercase
        guard moverIsWhite == (moverColor.lowercased() == "w") else {
            return "You can only move your own pieces."
        }
        let opponentIsWhite = !moverIsWhite
        let df = toXY.file - fromXY.file
        let dr = toXY.rank - fromXY.rank
        let kind = Character(piece.lowercased())

        // A king sliding two files is a castling attempt; castling has its
        // own rules (no check, no transit through check), so the geometry
        // checks below do not apply to it — and the piece landing square
        // (usually the rook, or a knight in the short case) is irrelevant.
        if kind == "k", abs(df) == 2 {
            return "Castling isn't available right now."
        }

        // A square holding one of the mover's own pieces is off limits.
        if let target = placement[to], target.isUppercase == moverIsWhite {
            return "You can't move onto your own \(pieceName(target))."
        }

        // Piece geometry, ignoring check and pins: a move that is not even
        // pseudo-legal gets the rule for that piece.
        if let geometry = geometryViolation(kind: kind, moverIsWhite: moverIsWhite,
                                             from: fromXY, to: toXY, df: df, dr: dr,
                                             placement: placement) {
            return geometry
        }

        // The shape is fine but the move is still illegal: only king
        // safety can explain it.
        let kingSquare = placement.first {
            $0.value.lowercased() == "k" && $0.value.isUppercase == moverIsWhite
        }?.key
        if kind == "k" {
            let enemyKing = placement.first {
                $0.value.lowercased() == "k" && $0.value.isUppercase != moverIsWhite
            }?.key
            if let enemyKing, isAdjacent(enemyKing, to) {
                return "Kings can't stand next to each other."
            }
            return "The king can't move into check."
        }
        if let kingSquare, isAttacked(kingSquare, byWhite: opponentIsWhite, placement: placement) {
            return "Your king is in check — that move doesn't get you out of it."
        }
        if let kingSquare,
           isPinned(kingSquare: kingSquare, pieceSquare: from, moverIsWhite: moverIsWhite,
                    placement: placement) {
            return "That \(pieceName(piece)) is pinned to your king."
        }
        return "That move would leave your king in check."
    }

    // MARK: Geometry

    /// The violation for a move no piece of `kind` could ever make
    /// (ignoring check/pins), or nil when the shape is pseudo-legal.
    private static func geometryViolation(kind: Character, moverIsWhite: Bool,
                                          from: (file: Int, rank: Int), to: (file: Int, rank: Int),
                                          df: Int, dr: Int,
                                          placement: [String: Character]) -> String? {
        switch kind {
        case "p":
            let forward = moverIsWhite ? 1 : -1
            if df == 0 {
                if dr == forward {
                    if placement[squareName(from.file, from.rank + forward)] != nil {
                        return "Pawns can't move straight ahead onto an occupied square."
                    }
                    return nil
                }
                if dr == 2 * forward, from.rank == (moverIsWhite ? 1 : 6) {
                    if placement[squareName(from.file, from.rank + forward)] != nil {
                        return "That pawn's path is blocked."
                    }
                    return nil
                }
                return "Pawns move straight forward."
            }
            if abs(df) == 1, dr == forward {
                if placement[squareName(to.file, to.rank)] == nil {
                    return "A pawn captures diagonally — there's nothing to capture there."
                }
                return nil // diagonal capture (en passant reaches the fallback)
            }
            return "Pawns capture diagonally one step forward."
        case "n":
            let afile = abs(df), arank = abs(dr)
            if (afile, arank) == (1, 2) || (afile, arank) == (2, 1) { return nil }
            return "Knights move in an L-shape."
        case "k":
            if abs(df) <= 1, abs(dr) <= 1 { return nil }
            return "Kings move one square."
        case "b", "r", "q":
            let diagonal = abs(df) == abs(dr)
            let straight = df == 0 || dr == 0
            let aligned = (kind == "q") ? (diagonal || straight)
                                        : (kind == "b" ? diagonal : straight)
            guard aligned else {
                return "A \(pieceName(kind)) can't move to that square."
            }
            if !pathClear(from: from, to: to, placement: placement) {
                return "The \(pieceName(kind))'s path is blocked."
            }
            return nil
        default:
            return nil
        }
    }

    /// Every square strictly between `from` and `to` is empty.
    private static func pathClear(from: (file: Int, rank: Int), to: (file: Int, rank: Int),
                                  placement: [String: Character]) -> Bool {
        let stepFile = (to.file - from.file).sameSign ?? 0
        let stepRank = (to.rank - from.rank).sameSign ?? 0
        var file = from.file + stepFile
        var rank = from.rank + stepRank
        while file != to.file || rank != to.rank {
            if placement[squareName(file, rank)] != nil { return false }
            file += stepFile
            rank += stepRank
        }
        return true
    }

    /// Is the side to move in `fen` in check? Checkmate counts (the king is
    /// still attacked) — the sound layer uses this to announce a move that
    /// delivers check.
    static func isKingInCheck(fen: String) -> Bool {
        guard let placement = Fen.placement(fen) else { return false }
        let sideToMove = Fen.sideToMove(fen)
        let kingPiece: Character = sideToMove == "w" ? "K" : "k"
        guard let kingSquare = placement.first(where: { $0.value == kingPiece })?.key else {
            return false
        }
        return isAttacked(kingSquare, byWhite: sideToMove != "w", placement: placement)
    }

    // MARK: Attack and pin detection

    private static let knightSteps = [(1, 2), (2, 1), (-1, 2), (-2, 1),
                                      (1, -2), (2, -1), (-1, -2), (-2, -1)]
    private static let orthogonal = [(1, 0), (-1, 0), (0, 1), (0, -1)]
    private static let diagonals = [(1, 1), (1, -1), (-1, 1), (-1, -1)]

    /// Is `square` attacked by any piece of the given color?
    private static func isAttacked(_ square: String, byWhite: Bool,
                                   placement: [String: Character]) -> Bool {
        guard let (file, rank) = coords(square) else { return false }
        // Pawns: a white pawn attacks upward, so it would stand one rank below.
        let pawnRank = rank + (byWhite ? -1 : 1)
        if (0...7).contains(pawnRank) {
            for df in [-1, 1] where (0...7).contains(file + df) {
                if let p = placement[squareName(file + df, pawnRank)],
                   p.isUppercase == byWhite, p.lowercased() == "p" { return true }
            }
        }
        // Knights and the king attack by proximity.
        for (df, dr) in knightSteps where (0...7).contains(file + df) && (0...7).contains(rank + dr) {
            if let p = placement[squareName(file + df, rank + dr)],
               p.isUppercase == byWhite, p.lowercased() == "n" { return true }
        }
        for df in -1...1 {
            for dr in -1...1 where !(df == 0 && dr == 0) {
                guard (0...7).contains(file + df), (0...7).contains(rank + dr) else { continue }
                if let p = placement[squareName(file + df, rank + dr)],
                   p.isUppercase == byWhite, p.lowercased() == "k" { return true }
            }
        }
        // Sliders: the first piece on each ray decides the ray.
        for (df, dr) in orthogonal {
            if let p = firstPieceOnRay(from: (file, rank), step: (df, dr), placement: placement),
               p.isUppercase == byWhite, "rq".contains(p.lowercased()) { return true }
        }
        for (df, dr) in diagonals {
            if let p = firstPieceOnRay(from: (file, rank), step: (df, dr), placement: placement),
               p.isUppercase == byWhite, "bq".contains(p.lowercased()) { return true }
        }
        return false
    }

    /// Is the piece on `pieceSquare` pinned: an enemy slider (opposite
    /// `moverIsWhite`) directly behind it along a ray from the king?
    private static func isPinned(kingSquare: String, pieceSquare: String, moverIsWhite: Bool,
                                 placement: [String: Character]) -> Bool {
        guard let (kf, kr) = coords(kingSquare), let (pf, pr) = coords(pieceSquare) else {
            return false
        }
        let df = pf - kf, dr = pr - kr
        let stepFile = df.sameSign ?? 0
        let stepRank = dr.sameSign ?? 0
        guard stepFile != 0 || stepRank != 0 else { return false }
        // Walk from the king: the first piece must be the piece in question,
        // the next (if any) an enemy slider of the ray's type.
        var file = kf + stepFile
        var rank = kr + stepRank
        var passedMover = false
        while (0...7).contains(file) && (0...7).contains(rank) {
            if let p = placement[squareName(file, rank)] {
                if !passedMover {
                    guard squareName(file, rank) == pieceSquare else { return false }
                    passedMover = true
                } else {
                    let rayIsDiagonal = stepFile != 0 && stepRank != 0
                    let sliders = rayIsDiagonal ? "bq" : "rq"
                    return p.isUppercase != moverIsWhite && sliders.contains(p.lowercased())
                }
            }
            file += stepFile
            rank += stepRank
        }
        return false
    }

    /// The first occupied square on a ray, nil when the ray is clear.
    private static func firstPieceOnRay(from: (file: Int, rank: Int), step: (Int, Int),
                                        placement: [String: Character]) -> Character? {
        var file = from.file + step.0
        var rank = from.rank + step.1
        while (0...7).contains(file) && (0...7).contains(rank) {
            if let p = placement[squareName(file, rank)] { return p }
            file += step.0
            rank += step.1
        }
        return nil
    }

    // MARK: Small helpers

    private static func isAdjacent(_ a: String, _ b: String) -> Bool {
        guard let (af, ar) = coords(a), let (bf, br) = coords(b) else { return false }
        return abs(af - bf) <= 1 && abs(ar - br) <= 1
    }

    private static let files = Array("abcdefgh")

    private static func coords(_ square: String) -> (file: Int, rank: Int)? {
        guard square.count >= 2,
              let f = square.first, let file = files.firstIndex(of: f),
              let r = square.last, ("1"..."8").contains(String(r)) else { return nil }
        return (file, Int(String(r))! - 1)
    }

    private static func squareName(_ file: Int, _ rank: Int) -> String {
        guard (0...7).contains(file), (0...7).contains(rank) else { return "e5" }
        return "\(files[file])\(rank + 1)"
    }

    private static func pieceName(_ piece: Character) -> String {
        switch piece.lowercased() {
        case "p": return "pawn"
        case "n": return "knight"
        case "b": return "bishop"
        case "r": return "rook"
        case "q": return "queen"
        case "k": return "king"
        default: return "piece"
        }
    }
}

private extension Int {
    /// +1 for positive, -1 for negative, nil for zero.
    var sameSign: Int? { self > 0 ? 1 : (self < 0 ? -1 : nil) }
}