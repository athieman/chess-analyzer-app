import Foundation

/// Per-ply analysis result produced by the engine pipeline.
public struct MoveAssessment: Codable, Sendable, Identifiable, Equatable {
    public var id: Int { ply }
    /// 1-based ply index in the game (1 = White's first move).
    public var ply: Int
    /// "w" or "b": who played this move.
    public var color: String
    public var uci: String
    public var san: String
    /// Engine evaluation of the position *before* the move, centipawns from
    /// the mover's perspective (mates normalised to ±9000+).
    public var evalBeforeCp: Int
    /// Engine evaluation of the position *after* the move, from the mover's
    /// perspective (mates normalised).
    public var evalAfterCp: Int?
    /// Centipawns lost versus the engine's best (nil for the final ply, which
    /// has no following position to evaluate).
    public var cpLoss: Int?
    public var classification: MoveClassification?
    /// Engine's best move at the position, if known.
    public var bestUci: String?
    public var bestSan: String?
    /// Plain-language explanation of why `bestUci` is best (filled lazily for
    /// bad moves when the review UI needs it).
    public var explanation: String?

    public init(
        ply: Int,
        color: String,
        uci: String,
        san: String,
        evalBeforeCp: Int,
        evalAfterCp: Int? = nil,
        cpLoss: Int? = nil,
        classification: MoveClassification? = nil,
        bestUci: String? = nil,
        bestSan: String? = nil,
        explanation: String? = nil
    ) {
        self.ply = ply
        self.color = color
        self.uci = uci
        self.san = san
        self.evalBeforeCp = evalBeforeCp
        self.evalAfterCp = evalAfterCp
        self.cpLoss = cpLoss
        self.classification = classification
        self.bestUci = bestUci
        self.bestSan = bestSan
        self.explanation = explanation
    }
}

/// Full-game analysis, stored per game.
public struct GameAnalysis: Codable, Sendable {
    /// Analysis engine identity (version/movetime) so stale analyses can be
    /// detected and redone when the configuration changes.
    public var engineInfo: String
    public var analyzedAt: Date
    /// Per-ply assessments, in order.
    public var plies: [MoveAssessment]
    /// Overall accuracy per side, in percent (nil while incomplete).
    public var accuracyWhite: Double?
    public var accuracyBlack: Double?
    /// Classification counts per side, keyed by classification raw value.
    public var countsWhite: [String: Int]
    public var countsBlack: [String: Int]

    public init(
        engineInfo: String,
        analyzedAt: Date = Date(),
        plies: [MoveAssessment] = [],
        accuracyWhite: Double? = nil,
        accuracyBlack: Double? = nil,
        countsWhite: [String: Int] = [:],
        countsBlack: [String: Int] = [:]
    ) {
        self.engineInfo = engineInfo
        self.analyzedAt = analyzedAt
        self.plies = plies
        self.accuracyWhite = accuracyWhite
        self.accuracyBlack = accuracyBlack
        self.countsWhite = countsWhite
        self.countsBlack = countsBlack
    }

    /// Aggregate accuracy and classification counts from completed plies.
    public mutating func finalize() {
        func aggregate(color: String) -> (Double?, [String: Int]) {
            var losses: [Int] = []
            var counts: [String: Int] = [:]
            for ply in plies where ply.color == color {
                if let loss = ply.cpLoss {
                    losses.append(loss)
                }
                if let cls = ply.classification {
                    counts[cls.rawValue, default: 0] += 1
                }
            }
            guard !losses.isEmpty else { return (nil, counts) }
            let acc = losses.map { accuracyPercent(forCpLoss: $0) }.reduce(0, +) / Double(losses.count)
            return (acc, counts)
        }
        (accuracyWhite, countsWhite) = aggregate(color: "w")
        (accuracyBlack, countsBlack) = aggregate(color: "b")
    }

    public func counts(for color: String) -> [String: Int] {
        color == "w" ? countsWhite : countsBlack
    }

    public func accuracy(for color: String) -> Double? {
        color == "w" ? accuracyWhite : accuracyBlack
    }
}

// MARK: - Mate normalisation

/// Engine mate encodings normalised to a centipawn-like scale so loss maths
/// and classification bands work uniformly. A side delivering mate in `n`
/// moves scores +9000+n; being mated in `n` scores -9000-n.
public enum MateNormalizer {
    public static let mateBase = 9000

    /// `scoreCp` and `mate` follow the engine's AnalysisResult convention:
    /// mate > 0 means the side to move mates in `mate` plies-to-moves,
    /// mate < 0 means it gets mated.
    public static func normalize(scoreCp: Int, mate: Int) -> Int {
        if mate > 0 { return mateBase + mate }
        if mate < 0 { return -mateBase + mate } // mate is negative; -9000 - |mate|
        return scoreCp
    }
}