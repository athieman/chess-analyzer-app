import Foundation

/// Win/draw/loss classification of a game from one player's perspective.
/// Shared by the account page, repertoire, and stats so the buckets always
/// agree.
enum GameResults {
    /// The player's color in the game, or nil when the record doesn't match.
    static func color(_ game: GameRecord, username: String) -> String? {
        game.color(of: username)
    }

    static func isWin(_ game: GameRecord, username: String) -> Bool {
        guard let color = color(game, username: username) else { return false }
        return (game.result == .whiteWin && color == "w") || (game.result == .blackWin && color == "b")
    }

    static func isDraw(_ game: GameRecord, username: String) -> Bool {
        game.result == .draw && color(game, username: username) != nil
    }

    static func isLoss(_ game: GameRecord, username: String) -> Bool {
        guard let color = color(game, username: username) else { return false }
        return (game.result == .blackWin && color == "w") || (game.result == .whiteWin && color == "b")
    }

    /// The opponent's name in the game (both names when the side can't be
    /// determined from the record).
    static func opponentName(_ game: GameRecord, username: String) -> String {
        switch color(game, username: username) {
        case "w": return game.black
        case "b": return game.white
        default: return "\(game.white) \(game.black)"
        }
    }

    /// The player's rating in the game, when the record carries one.
    static func rating(_ game: GameRecord, username: String) -> Int? {
        switch color(game, username: username) {
        case "w": return game.whiteRating
        case "b": return game.blackRating
        default: return nil
        }
    }
}
