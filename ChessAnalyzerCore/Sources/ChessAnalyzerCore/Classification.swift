import Foundation

/// chess.com-style move classification.
///
/// The exact bands chess.com uses are not public; these approximate them from
/// centipawn loss (and win-probability swings), in the same spirit as the
/// classifications lichess and chess.com display. `brilliant` is approximated:
/// the engine's best move that is *not* a capture yet swings the evaluation by
/// at least `brilliantGainCp` counts as sacrifice-like.
public enum MoveClassification: String, Codable, Sendable, CaseIterable, Identifiable {
    case brilliant
    case best
    case excellent
    case good
    case inaccuracy
    case mistake
    case blunder

    public var id: String { rawValue }

    /// chess.com-like symbol shown next to the move.
    public var symbol: String {
        switch self {
        case .brilliant: return "!!"
        case .best: return "!"
        case .excellent: return "!"
        case .good: return ""
        case .inaccuracy: return "?!"
        case .mistake: return "?"
        case .blunder: return "??"
        }
    }

    public var label: String {
        switch self {
        case .brilliant: return "Brilliant"
        case .best: return "Best"
        case .excellent: return "Excellent"
        case .good: return "Good"
        case .inaccuracy: return "Inaccuracy"
        case .mistake: return "Mistake"
        case .blunder: return "Blunder"
        }
    }

    /// Classification thresholds in centipawns of loss, ordered from best.
    public static let excellentMaxCpLoss = 30
    public static let goodMaxCpLoss = 70
    public static let inaccuracyMaxCpLoss = 150
    public static let mistakeMaxCpLoss = 300
    /// A quiet best move that gives up at least this much material (by FEN
    /// comparison) while the position stays within this much of even counts as
    /// "brilliant-like" (a sacrifice the engine still likes).
    public static let brilliantMaterialSacrificeCp = 100
    /// The position must not be worse than this (from the sacrificer's
    /// perspective) for a material-giving quiet best move to count as
    /// "brilliant".
    public static let brilliantMinEvalBeforeCp = -50
    /// The opponent's best score after the sacrifice must stay at or below
    /// this (from their perspective) for the sacrifice to count as sound.
    public static let brilliantMaxOpponentGainCp = 50
    /// Losing a clearly winning position (> +winLossSwingFromCp) and landing
    /// in a clearly losing one (< -winLossSwingToCp) is a blunder regardless
    /// of the raw loss size.
    public static let winLossSwingFromCp = 200
    public static let winLossSwingToCp = -200
}

/// Classify a played move from its centipawn loss and context.
///
/// - Parameters:
///   - lossCp: centipawns lost versus the engine's best evaluation.
///   - isEngineBest: the played move is the engine's top choice.
///   - brilliantCandidate: the engine's best move is quiet (no capture,
///     castling, or promotion) yet sacrifices material while the position
///     stays sound — the sacrifice-like approximation of chess.com's
///     "Brilliant". Computed by the pipeline from the FENs.
///   - evalBeforeCp / evalAfterCp: evaluation before the move and after it,
///     from the mover's perspective (win/loss swing detection).
public func classifyMove(
    lossCp: Int,
    isEngineBest: Bool,
    brilliantCandidate: Bool = false,
    evalBeforeCp: Int = 0,
    evalAfterCp: Int = 0
) -> MoveClassification {
    if isEngineBest {
        return brilliantCandidate ? .brilliant : .best
    }
    // A collapse from clearly winning to clearly losing is a blunder even if
    // the raw centipawn loss is smaller than the threshold.
    if evalBeforeCp >= MoveClassification.winLossSwingFromCp
        && evalAfterCp <= MoveClassification.winLossSwingToCp
    {
        return .blunder
    }
    switch lossCp {
    case ...MoveClassification.excellentMaxCpLoss:
        return .excellent
    case ...MoveClassification.goodMaxCpLoss:
        return .good
    case ...MoveClassification.inaccuracyMaxCpLoss:
        return .inaccuracy
    case ...MoveClassification.mistakeMaxCpLoss:
        return .mistake
    default:
        return .blunder
    }
}

/// Map a centipawn loss to a per-move accuracy percentage.
///
/// chess.com's accuracy formula is not public; this is a smooth, monotone
/// approximation in the same spirit (100% for perfect play, decaying with the
/// loss, asymptotically approaching 0 for enormous losses).
public func accuracyPercent(forCpLoss loss: Int) -> Double {
    let l = Double(max(0, loss))
    // 100 / (1 + (loss/250)^1.6): 0cp -> 100, 50 -> ~92.9, 100 -> ~81.3,
    // 200 -> ~59, 300 -> ~43.
    return 100.0 / (1.0 + pow(l / 250.0, 1.6))
}