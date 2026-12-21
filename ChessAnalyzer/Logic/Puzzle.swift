import Foundation

/// One practice puzzle: a position from the player's own games in which
/// they played a mistake or blunder, with the engine's best move as the
/// answer. `id` is stable (game + ply) so solve history survives rebuilds.
struct PuzzleRecord: Codable, Identifiable, Equatable {
    /// "<profileId>/<gameId>#<ply>"
    var id: String
    var profileId: String
    var gameId: String
    /// The position BEFORE the bad move — the puzzle's starting point.
    var fen: String
    /// The side the player was on ("w"/"b"); puzzles show from their view.
    var color: String
    var bestUci: String
    var bestSan: String
    /// The bad move the player actually played (for context in the list).
    var playedSan: String
    /// chess.com-style classification of the bad move ("mistake"/"blunder").
    var classification: String
    /// The opponent's name, for the list rows.
    var opponent: String
    var addedAt: Date
    var solvedCount: Int = 0
    var lastSolvedAt: Date? = nil
}
