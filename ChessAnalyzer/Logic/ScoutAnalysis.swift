import Foundation

/// Aggregation of per-game engine analyses for the scout screen: what the
/// opponent's play looks like overall and where it breaks down. Pure over
/// the analysis records so the maths is unit-tested.
enum ScoutAnalysis {
    /// One game's play-phase bucket. Buckets are by ply: the opening is the
    /// first 20 moves, the middlegame through move 60, the endgame after.
    enum Phase: String, CaseIterable {
        case opening = "Opening"
        case middlegame = "Middlegame"
        case endgame = "Endgame"

        static func phase(forPly ply: Int) -> Phase {
            switch ply {
            case ...40: return .opening
            case 41...120: return .middlegame
            default: return .endgame
            }
        }
    }

    struct PhaseStat: Identifiable {
        var id: String { name }
        var name: String
        /// The opponent's non-book moves in the phase.
        var moves: Int
        /// Mistakes + blunders as a percentage of the phase's non-book moves.
        var mistakeBlunderRate: Double
    }

    struct Summary {
        var gamesAnalyzed: Int
        /// The opponent's average game accuracy, or nil with no data.
        var avgAccuracy: Double?
        /// Mistakes + blunders per 100 of the opponent's non-book moves.
        var mistakeBlunderRate: Double?
        /// Total blunders across the analyzed games.
        var blunders: Int
        /// Classification key -> count of the opponent's moves.
        var counts: [String: Int] = [:]
        var phases: [PhaseStat] = []
    }

    /// Summarize analyses from the OPPONENT's perspective: their color's
    /// accuracy and classification counts, bucketed by play phase. Book
    /// moves are excluded from rate denominators (they are not judgments).
    static func summarize(
        _ results: [(game: GameRecord, analysis: GameAnalysis)],
        username: String
    ) -> Summary {
        var summary = Summary(gamesAnalyzed: 0, avgAccuracy: nil,
                              mistakeBlunderRate: nil, blunders: 0)
        var accuracies: [Double] = []
        var phaseMoves: [Phase: Int] = [:]
        var phaseBad: [Phase: Int] = [:]
        var nonBookMoves = 0

        for (game, analysis) in results {
            guard let color = game.color(of: username)?.lowercased() else { continue }
            summary.gamesAnalyzed += 1

            if color == "w", let acc = analysis.accuracyWhite {
                accuracies.append(acc)
            } else if color == "b", let acc = analysis.accuracyBlack {
                accuracies.append(acc)
            }

            let counts = color == "w" ? analysis.countsWhite : analysis.countsBlack
            for (key, count) in counts {
                summary.counts[key, default: 0] += Int(count)
            }
            summary.blunders += Int(counts["blunder"] ?? 0)

            for ply in analysis.plies where ply.color.lowercased() == color {
                guard let classification = ply.classification else { continue }
                if classification == .book { continue }
                nonBookMoves += 1
                let phase = Phase.phase(forPly: Int(ply.ply))
                phaseMoves[phase, default: 0] += 1
                if classification == .mistake || classification == .blunder {
                    phaseBad[phase, default: 0] += 1
                }
            }
        }

        guard summary.gamesAnalyzed > 0 else { return summary }
        if !accuracies.isEmpty {
            summary.avgAccuracy = accuracies.reduce(0, +) / Double(accuracies.count)
        }
        if nonBookMoves > 0 {
            let bad = (phaseBad[.opening] ?? 0) + (phaseBad[.middlegame] ?? 0) + (phaseBad[.endgame] ?? 0)
            summary.mistakeBlunderRate = Double(bad) / Double(nonBookMoves) * 100
        }
        summary.phases = Phase.allCases.compactMap { phase in
            let moves = phaseMoves[phase] ?? 0
            guard moves > 0 else { return nil }
            return PhaseStat(
                name: phase.rawValue,
                moves: moves,
                mistakeBlunderRate: Double(phaseBad[phase] ?? 0) / Double(moves) * 100)
        }
        return summary
    }
}