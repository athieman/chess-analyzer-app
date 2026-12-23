import Foundation

/// A game replayed through the Rust engine: UCI moves paired with their SAN,
/// the position FENs, and any replay error.
struct ReplayOutcome {
    var moves: [(uci: String, san: String)]
    var fens: [String]
    var errorMessage: String?
}

/// A move played outside the game's main line — either beyond the game's
/// final position or branched off mid-game. Steps form one linear line that
/// diverges from the game at `GameReviewView.explorationRoot`.
struct ExplorationStep: Identifiable {
    let id = UUID()
    let uci: String
    let san: String
    /// Position after this move.
    let fen: String
    /// Engine suggestion at this position (nil while searching).
    var bestUci: String?
    var bestSan: String?
    /// Engine result for this step's position (nil while searching), in the
    /// raw search-score form `classifyExploredMove` expects.
    var evalScore: Int32?
    var evalMate: Int32?
    /// chess.com-style classification of the move that led here, computed
    /// like a real game move once both neighbouring evaluations are known.
    var classification: MoveClassification?
}

/// The engine's evaluation of the position an explored line branches off
/// from, so the first explored move can be classified.
struct RootEval {
    let root: Int
    let score: Int32
    let mate: Int32
    let best: String?
}

/// One "find the better move" practice session, paused at a bad move.
struct TrainingSession: Equatable {
    /// 1-based ply of the bad move being reviewed.
    var ply: Int
    enum Phase: Equatable {
        case asking(userMove: String?)
        case result(userMove: String, correct: Bool)
    }
    var phase: Phase = .asking(userMove: nil)
}