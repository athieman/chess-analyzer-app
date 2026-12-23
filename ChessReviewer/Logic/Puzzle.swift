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
    /// Plain-language explanation of why the best move is best, carried over
    /// from the source analysis. Shown (and spoken) when the puzzle is
    /// answered; nil on records built before this field existed or analyses
    /// without one.
    var explanation: String? = nil
    /// The opponent's name, for the list rows.
    var opponent: String
    /// The position BEFORE the opponent's move that led to `fen`, and that
    /// move in UCI. When present the puzzle screen pauses briefly, then
    /// animates the opponent's move (with its squares highlighted) before
    /// handing the board over. Absent on records stored before this field
    /// existed (they decode to nil and simply show no reveal).
    var setupFen: String? = nil
    var lastMove: String? = nil
    var addedAt: Date
    var solvedCount: Int = 0
    var lastSolvedAt: Date? = nil
}
