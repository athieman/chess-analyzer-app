import Foundation

/// Captured pieces for both sides plus the material balance, derived from a
/// game's replayed moves.
struct CaptureInfo {
    /// Pieces White captured, as FEN characters (lowercase = black pieces).
    var byWhite: [Character] = []
    /// Pieces Black captured, as FEN characters (uppercase = white pieces).
    var byBlack: [Character] = []
    /// White material minus black material, in pawn units.
    var materialDiff: Int = 0
}

/// Pure capture-walking logic for a replayed game, split out of the review
/// view so it can be unit tested without any UI.
///
/// Conventions:
/// - `moves` are UCI strings from the engine replay (promotions carry the
///   5th character; the destination is always characters 3–4).
/// - `fens[i]` is the position BEFORE move `i` (so `fens` has one more
///   entry than `moves` on a complete replay).
/// - Captured pieces are stored in the color of the side that LOST them,
///   matching FEN case, so a renderer can draw them directly.
enum CaptureSummarizer {
    private static let pieceValues: [Character: Int] = ["p": 1, "n": 3, "b": 3, "r": 5, "q": 9]

    /// Captures after the first `ply` moves of the game.
    static func summary(moves: [(uci: String, san: String)], fens: [String], ply: Int) -> CaptureInfo {
        var info = CaptureInfo()
        for i in 0..<min(ply, moves.count) {
            recordCapture(of: moves[i].uci, in: fens, at: i, into: &info)
        }
        return finalize(info)
    }

    /// Captures after EVERY prefix of the game: one entry per ply, so the
    /// review view can look up the player rows in O(1) as it steps through
    /// the game instead of re-walking the move list on every render.
    static func prefixSummaries(moves: [(uci: String, san: String)], fens: [String]) -> [CaptureInfo] {
        var summaries: [CaptureInfo] = [CaptureInfo()]
        var current = CaptureInfo()
        for i in 0..<moves.count {
            recordCapture(of: moves[i].uci, in: fens, at: i, into: &current)
            summaries.append(finalize(current))
        }
        return summaries
    }

    /// Fold one move's capture (if any) into the running summary.
    private static func recordCapture(of uci: String, in fens: [String], at i: Int, into info: inout CaptureInfo) {
        guard i < fens.count, let placement = Fen.placement(fens[i]) else { return }
        guard uci.count >= 4 else { return }
        let from = String(uci.prefix(2))
        let to = String(uci.dropFirst(2).prefix(2))
        if let captured = placement[to] {
            // A move onto an occupied square is always a capture.
            if placement[from]?.isUppercase == true {
                info.byWhite.append(captured)
            } else {
                info.byBlack.append(captured)
            }
        } else if let mover = placement[from], mover == "p" || mover == "P" {
            // En passant: a pawn's diagonal move onto an empty square.
            // The captured pawn is the other pawn on the destination's
            // file (the mover and captured pawn always share a file
            // column in en passant). A king also moves diagonally, so
            // the pawn check above is required. White ('P') captures
            // forward (+1 rank), black ('p') backward (-1 rank).
            guard let fromFile = from.first, let toFile = to.first,
                  let fromRank = from.last?.wholeNumberValue, let toRank = to.last?.wholeNumberValue else { return }
            let fileDelta = abs(Int(toFile.asciiValue ?? 0) - Int(fromFile.asciiValue ?? 0))
            let diagonal = fromFile != toFile
                && fileDelta == 1
                && abs(toRank - fromRank) == 1
                && (mover == "P" ? toRank - fromRank == 1 : toRank - fromRank == -1)
            if diagonal {
                // White captured a black pawn; black captured a white one.
                if mover == "P" {
                    info.byWhite.append("p")
                } else {
                    info.byBlack.append("P")
                }
            }
        }
    }

    /// Captured pieces derived from the position alone — for views that
    /// carry no move history (the puzzle screen). Each side's piece count
    /// is compared against the standard starting set; whatever is missing
    /// counts as captured. A promoted queen reads as "one pawn missing"
    /// rather than an extra queen, which is the honest history-free answer:
    /// a pawn IS off the board either way.
    static func fromPosition(fen: String) -> CaptureInfo {
        var info = CaptureInfo()
        guard let placement = Fen.placement(fen) else { return info }
        let start: [Character: Int] = ["p": 8, "n": 2, "b": 2, "r": 2, "q": 1]
        var white: [Character: Int] = [:]
        var black: [Character: Int] = [:]
        for piece in placement.values {
            let kind = Character(piece.lowercased())
            guard kind != "k" else { continue }
            if piece.isUppercase { white[kind, default: 0] += 1 }
            else { black[kind, default: 0] += 1 }
        }
        // White captured the black pieces that are missing; vice versa.
        for (kind, count) in start {
            let whiteMissing = max(0, count - (black[kind] ?? 0))
            let blackMissing = max(0, count - (white[kind] ?? 0))
            info.byWhite.append(contentsOf: Array(
                repeating: Character(String(kind).lowercased()), count: whiteMissing))
            info.byBlack.append(contentsOf: Array(
                repeating: Character(String(kind).uppercased()), count: blackMissing))
        }
        return finalize(info)
    }

    /// Sort both lists by value (queens first) and compute the material
    /// balance from what each side has captured, in pawn units
    /// (chess.com's convention). Counting the live board instead would
    /// inflate the chip after a promotion, where the promoted piece adds
    /// material no capture accounts for.
    private static func finalize(_ info: CaptureInfo) -> CaptureInfo {
        var info = info
        let rank: (Character) -> Int = { pieceValues[$0.lowercased().first ?? $0] ?? 0 }
        info.byWhite.sort(by: { rank($0) > rank($1) })
        info.byBlack.sort(by: { rank($0) > rank($1) })
        info.materialDiff = info.byWhite.reduce(0) { $0 + rank($1) }
            - info.byBlack.reduce(0) { $0 + rank($1) }
        return info
    }
}