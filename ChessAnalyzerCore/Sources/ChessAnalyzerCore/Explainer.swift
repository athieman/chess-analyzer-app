import Foundation

/// Everything the explainer needs to describe why the engine's best move is
/// best, in plain chess language. All evaluations are centipawns from the
/// mover's perspective; mates are normalised to ±9000+.
public struct ExplanationContext: Sendable {
    /// SAN of the engine's best move (e.g. "Nf3", "Qxf7#", "O-O").
    public var bestSan: String
    /// Value of the position with the engine's best move (the position's
    /// evaluation from the mover's perspective).
    public var evalBestCp: Int
    /// Value after the move actually played (nil on the final ply).
    public var evalPlayedCp: Int?
    /// 1-based ply number of the move (used for opening-phase phrasing).
    public var ply: Int
    /// SAN of the move actually played.
    public var playedSan: String

    public init(
        bestSan: String,
        evalBestCp: Int,
        evalPlayedCp: Int?,
        ply: Int,
        playedSan: String
    ) {
        self.bestSan = bestSan
        self.evalBestCp = evalBestCp
        self.evalPlayedCp = evalPlayedCp
        self.ply = ply
        self.playedSan = playedSan
    }

    /// Centipawns the played move lost versus the best move.
    public var lossCp: Int? {
        guard let played = evalPlayedCp else { return nil }
        return max(0, evalBestCp - played)
    }
}

/// Generates a short, plain-language explanation of the engine's best move.
///
/// The rules are deliberately simple and honest: they describe what the move
/// does in classical chess terms (checkmate, wins material, develops, casts,
/// keeps the advantage, ...) based on the evaluation gap and the move's shape.
/// Nothing pretends to deep positional understanding.
public enum Explainer {
    public static func explainBestMove(_ ctx: ExplanationContext) -> String {
        let loss = ctx.lossCp ?? 0
        var reason: String

        switch true {
        case ctx.bestSan.hasSuffix("#"):
            reason = "delivers checkmate"
        case ctx.bestSan.hasSuffix("+") && loss >= 150 && ctx.evalBestCp >= 0:
            reason = "gives check to seize the initiative and turn the game around"
        case ctx.bestSan.hasSuffix("+"):
            reason = "gives check to keep the initiative"
        case loss >= 400 && ctx.evalBestCp >= 300:
            reason = "converts the winning advantage decisively"
        case loss >= 400:
            reason = "punishes the mistake and wins material or the game"
        case ctx.bestSan.contains("x") && loss >= 120:
            reason = "wins material with the capture"
        case loss >= 120:
            reason = "regains the material or seizes a decisive advantage"
        case ctx.bestSan == "O-O" || ctx.bestSan == "O-O-O":
            reason = "casts the king to safety and brings a rook into the game"
        case ctx.ply <= 24 && (ctx.bestSan.hasPrefix("N") || ctx.bestSan.hasPrefix("B")):
            reason = "develops a piece toward the center"
        case ctx.evalBestCp >= 150:
            reason = "keeps a strong advantage and maintains the pressure"
        case ctx.evalBestCp <= -150:
            reason = "is the most resilient defense and keeps the game alive"
        default:
            reason = "keeps the position under control and preserves the best chances"
        }

        var text = "The best move is \(ctx.bestSan) because it \(reason)."

        if loss > 0 {
            if loss >= 300 {
                text += " \(ctx.playedSan) was too costly — it handed over about \(loss) centipawns."
            } else {
                text += " \(ctx.playedSan) let about \(loss) centipawns of advantage slip away."
            }
        }
        return text
    }
}