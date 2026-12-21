import Foundation

/// One opening family: games sharing an opening's first moves, with the
/// player's W/D/L inside it.
struct OpeningFamily: Identifiable {
    /// Grouping key from `OpeningNames.playerOpening` (carries the color so
    /// facing an opening and playing it stay separate rows).
    var id: String { key }
    var key: String
    var title: String
    var games: [GameRecord] = []
    var wins = 0
    var draws = 0
    var losses = 0

    var total: Int { wins + draws + losses }

    /// Games with an undetermined result (e.g. chess.com's "*" for an
    /// unfinished game) or no recognized player: counted in the family,
    /// not in W/D/L.
    var unknown: Int { games.count - total }
}

/// Aggregates a player's games into opening families, ordered by size.
/// Games group under their opening as THE PLAYER sees it:
/// `OpeningNames.playerOpening` names White games by White's moves and
/// classifies Black games by the player's own first move (the opponent's
/// opening is not the player's).
enum OpeningFamilies {
    /// Games with no moves at all cannot be classified and are skipped.
    static func build(games: [GameRecord], username: String) -> [OpeningFamily] {
        var byKey: [String: OpeningFamily] = [:]
        var order: [String] = []
        for game in games {
            let moves = Array(game.pgnMoves.prefix(8))
            guard !moves.isEmpty else { continue }
            let color = GameResults.color(game, username: username) ?? "w"
            let opening = OpeningNames.playerOpening(moves: moves, color: color)
            if byKey[opening.key] == nil {
                byKey[opening.key] = OpeningFamily(key: opening.key, title: opening.title)
                order.append(opening.key)
            }
            var family = byKey[opening.key]!
            family.games.append(game)
            if GameResults.isWin(game, username: username) {
                family.wins += 1
            } else if GameResults.isDraw(game, username: username) {
                family.draws += 1
            } else if GameResults.isLoss(game, username: username) {
                family.losses += 1
            }
            byKey[opening.key] = family
        }
        return order.compactMap { byKey[$0] }
            .sorted { $0.games.count > $1.games.count }
    }
}