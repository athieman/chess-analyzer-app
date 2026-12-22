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

    /// The most common NAMED opening among the family's games (from
    /// `OpeningNames`), when the table recognizes one. Fallback titles like
    /// "1...d5" are honest but meaningless; the dominant name says what the
    /// family actually contains ("Scandinavian Defense", "Owen's Defense",
    /// …). The repertoire row shows it as a caption.
    var dominantOpening: String?
    var dominantOpeningCount: Int = 0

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
            let color = GameResults.color(game, username: username) ?? "w"
            // Fewer plies than the opening minimum (the player's second
            // move): not an opening yet.
            guard moves.count >= OpeningNames.minimumPlies(playerColor: color) else { continue }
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
            .map(namedDominantOpenings)
    }

    /// Attach each family's dominant NAMED opening (the table's longest
    /// prefix match over the game's moves) so fallback titles like "1...d5"
    /// can say what they contain. Ties break toward the earlier-listed name;
    /// families with no recognized game get no caption.
    private static func namedDominantOpenings(_ family: OpeningFamily) -> OpeningFamily {
        var family = family
        var counts: [String: Int] = [:]
        for game in family.games {
            let moves = Array(game.pgnMoves.prefix(8))
            guard let name = OpeningNames.name(forMoves: moves) else { continue }
            counts[name, default: 0] += 1
        }
        if let (name, count) = counts.max(by: { $0.value < $1.value }) {
            family.dominantOpening = name
            family.dominantOpeningCount = count
        }
        return family
    }
}