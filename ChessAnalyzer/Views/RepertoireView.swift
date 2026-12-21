import SwiftUI

/// The player's openings, aggregated from the account's games: each row is
/// an opening family (grouped by the first two moves, named when the
/// opening table recognizes it) with the player's W/D/L in it. Tapping a
/// family drills into its games.
struct RepertoireView: View {
    @EnvironmentObject private var model: AppModel
    let profile: PlayerProfile

    struct Family {
        var key: String
        var title: String
        var games: [GameRecord] = []
        var wins = 0
        var draws = 0
        var losses = 0

        var total: Int { wins + draws + losses }
        /// Games with an undetermined result (e.g. chess.com's "*" for an
        /// unfinished game): counted in the family, not in W/D/L.
        var unknown: Int { games.count - total }
    }

    /// Games group under their opening as THE PLAYER sees it:
    /// `OpeningNames.playerOpening` names White games by White's moves and
    /// classifies Black games by the player's own first move (the
    /// opponent's opening is not the player's), with the color in the key
    /// so facing an opening and playing it stay separate rows.
    private var families: [Family] {
        var byKey: [String: Family] = [:]
        var order: [String] = []
        for game in model.games[profile.id] ?? [] {
            let moves = Array(game.pgnMoves.prefix(8))
            guard !moves.isEmpty else { continue }
            let color = GameResults.color(game, username: profile.username) ?? "w"
            let opening = OpeningNames.playerOpening(moves: moves, color: color)
            if byKey[opening.key] == nil {
                byKey[opening.key] = Family(key: opening.key, title: opening.title)
                order.append(opening.key)
            }
            var family = byKey[opening.key]!
            family.games.append(game)
            if GameResults.isWin(game, username: profile.username) { family.wins += 1 }
            else if GameResults.isDraw(game, username: profile.username) { family.draws += 1 }
            else if GameResults.isLoss(game, username: profile.username) { family.losses += 1 }
            byKey[opening.key] = family
        }
        return order.compactMap { byKey[$0] }
            .sorted { $0.games.count > $1.games.count }
    }

    var body: some View {
        List {
            if families.isEmpty {
                Text("Analyze or download games first — the repertoire builds from your game history.")
                    .foregroundStyle(.secondary)
            }
            ForEach(families, id: \.key) { family in
                // Closure-form link with the family captured directly: the
                // value-based form registered its destination on this pushed
                // view and the drill-down push silently went nowhere.
                NavigationLink {
                    FamilyGamesView(family: family, profile: profile)
                } label: {
                    FamilyRow(family: family)
                }
            }
        }
        .navigationTitle("Repertoire")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct FamilyRow: View {
    let family: RepertoireView.Family

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(family.title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(family.games.count) games")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Text("\(family.wins)W").foregroundStyle(.green)
                Text("\(family.draws)D").foregroundStyle(.secondary)
                Text("\(family.losses)L").foregroundStyle(.red)
                if family.unknown > 0 {
                    Text("\(family.unknown) ?").foregroundStyle(.secondary)
                }
                if family.total > 0 {
                    Text("\(Int((Double(family.wins) / Double(family.total) * 100).rounded()))%")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
            }
            .font(.caption)
        }
        .padding(.vertical, 2)
    }
}

/// The games in one opening family, newest first.
private struct FamilyGamesView: View {
    let family: RepertoireView.Family
    let profile: PlayerProfile

    var body: some View {
        List {
            ForEach(family.games) { game in
                // Closure-form link into the review directly. Value-based
                // pushes from inside this closure-pushed view corrupted the
                // navigation stack: the route enqueued (and even instantiated
                // the review, starting its analysis) but never displayed —
                // the screen stayed put, then flashed and bounced back.
                // The root-registered value routes work fine from views that
                // were themselves pushed by value; they misbehave one level
                // below a closure push.
                NavigationLink {
                    GameReviewView(game: game, profile: profile)
                } label: {
                    GameRow(game: game, profile: profile)
                }
            }
        }
        .navigationTitle(family.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
