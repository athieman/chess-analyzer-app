import Foundation

/// The engine's evaluation of one position, with mates already normalised to
/// a centipawn-like scale (see `MateNormalizer`).
public struct PositionEvaluation: Sendable {
    /// Engine's best move, UCI notation.
    public var bestUci: String
    /// Engine's best move in SAN, when known.
    public var bestSan: String?
    /// Best score in centipawns from the side-to-move's perspective
    /// (mates normalised to ±9000+).
    public var bestScoreCp: Int
    /// Completed search depth, for display.
    public var depth: Int

    public init(bestUci: String, bestSan: String? = nil, bestScoreCp: Int, depth: Int = 0) {
        self.bestUci = bestUci
        self.bestSan = bestSan
        self.bestScoreCp = bestScoreCp
        self.depth = depth
    }
}

/// Position analysis service. Implemented by the app on top of the Hobbes
/// engine; faked in tests.
public protocol PositionAnalyzer: AnyObject {
    /// Analyse `fen` for `movetimeMs` milliseconds and return the best move
    /// and normalised score.
    func evaluate(fen: String, movetimeMs: UInt64) throws -> PositionEvaluation
}

/// A game move paired with its SAN (as produced by replay).
public struct AnalyzedMove: Sendable {
    public var uci: String
    public var san: String
    public init(uci: String, san: String) {
        self.uci = uci
        self.san = san
    }
}

/// Analyse a whole game: one engine evaluation per position, centipawn losses
/// derived from consecutive evaluations, chess.com-style classification, and
/// precomputed explanations for mistakes and blunders.
///
/// `fens` must contain one position per ply plus the final position
/// (`fens.count == moves.count + 1`), as produced by `replaySAN`.
public func analyzeGame(
    moves: [AnalyzedMove],
    fens: [String],
    analyzer: PositionAnalyzer,
    movetimeMs: UInt64,
    engineInfo: String,
    onProgress: ((Int, Int) -> Void)? = nil
) throws -> GameAnalysis {
    precondition(fens.count == moves.count + 1, "fens must cover every ply plus the final position")

    var evals: [PositionEvaluation] = []
    evals.reserveCapacity(fens.count)
    for (index, fen) in fens.enumerated() {
        evals.append(try analyzer.evaluate(fen: fen, movetimeMs: movetimeMs))
        onProgress?(index + 1, fens.count)
    }

    var analysis = GameAnalysis(engineInfo: engineInfo)

    for i in 0..<moves.count {
        let mover = Fen.sideToMove(fens[i])
        let before = evals[i]
        let afterEval = evals[i + 1]

        // Value of the position before the move (mover's perspective), and
        // the value after it: the opponent's best at the next position,
        // flipped. Mates are already normalised, so the arithmetic is uniform.
        let evalBeforeCp = before.bestScoreCp
        let evalAfterCp = -afterEval.bestScoreCp
        let lossCp = evalBeforeCp - evalAfterCp

        let isBest = moves[i].uci == before.bestUci

        // Brilliant approximation: the engine's best move is quiet (not a
        // capture, castle, or promotion), the opponent's best reply still
        // cannot equalise (the sacrifice is sound), and material is given up
        // within the next two plies — i.e. the opponent actually takes, and
        // the position stays sound. Sacrifices only materialise after the
        // capture, hence the two-ply window.
        var brilliantCandidate = false
        if isBest, i + 2 < fens.count {
            let san = moves[i].san
            let quiet = !san.contains("x") && san != "O-O" && san != "O-O-O" && !san.contains("=")
            if quiet,
               let materialDelta = Material.deltaForMover(before: fens[i], after: fens[i + 2]),
               materialDelta <= -MoveClassification.brilliantMaterialSacrificeCp,
               // The sacrificer must not already be losing...
               evalBeforeCp >= MoveClassification.brilliantMinEvalBeforeCp,
               // ...and the sacrifice must be sound: the opponent's best
               // evaluation at the next position stays small.
               afterEval.bestScoreCp <= MoveClassification.brilliantMaxOpponentGainCp {
                brilliantCandidate = true
            }
        }

        let classification = classifyMove(
            lossCp: lossCp,
            isEngineBest: isBest,
            brilliantCandidate: brilliantCandidate,
            evalBeforeCp: evalBeforeCp,
            evalAfterCp: evalAfterCp
        )

        // Precompute explanations for the moves a reviewer would want to
        // revisit (mistakes and blunders with a known best move).
        var explanation: String?
        switch classification {
        case .mistake, .blunder:
            if let bestSan = before.bestSan {
                explanation = Explainer.explainBestMove(ExplanationContext(
                    bestSan: bestSan,
                    evalBestCp: evalBeforeCp,
                    evalPlayedCp: evalAfterCp,
                    ply: i + 1,
                    playedSan: moves[i].san
                ))
            }
        default:
            break
        }

        analysis.plies.append(MoveAssessment(
            ply: i + 1,
            color: mover,
            uci: moves[i].uci,
            san: moves[i].san,
            evalBeforeCp: evalBeforeCp,
            evalAfterCp: evalAfterCp,
            cpLoss: lossCp,
            classification: classification,
            bestUci: before.bestUci,
            bestSan: before.bestSan,
            explanation: explanation
        ))
    }

    analysis.finalize()
    return analysis
}