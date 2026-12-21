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
        var name: String?
        var moves: [String]
        var games: [GameRecord] = []
        var wins = 0
        var draws = 0
        var losses = 0

        var total: Int { wins + draws + losses }

        var title: String {
            if let name { return name }
            return OpeningNames.displayText(forMoves: moves)
        }

        /// Display text when unnamed: the opening moves.
        var subtitle: String? { name == nil ? OpeningNames.displayText(forMoves: moves) : nil }
    }

    /// Games group under their recognized NAME when there is one (all
    /// Sicilian lines merge into one row); unrecognized openings group by
    /// their first two moves. Grouping by move prefix alone repeated the
    /// same name on several rows, one per variation.
    private var families: [Family] {
        var byKey: [String: Family] = [:]
        var order: [String] = []
        for game in model.games[profile.id] ?? [] {
            let moves = Array(game.pgnMoves.prefix(8))
            guard !moves.isEmpty else { continue }
            let name = OpeningNames.name(forMoves: moves)
            let key = name ?? "moves:" + OpeningNames.familyKey(forMoves: moves)
            if byKey[key] == nil {
                byKey[key] = Family(
                    key: key,
                    name: name,
                    moves: Array(game.pgnMoves.prefix(4)))
                order.append(key)
            }
            var family = byKey[key]!
            family.games.append(game)
            if GameResults.isWin(game, username: profile.username) { family.wins += 1 }
            else if GameResults.isDraw(game, username: profile.username) { family.draws += 1 }
            else if GameResults.isLoss(game, username: profile.username) { family.losses += 1 }
            byKey[key] = family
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
                NavigationLink(value: RepertoireRoute.family(family.key)) {
                    FamilyRow(family: family)
                }
            }
        }
        .navigationTitle("Repertoire")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: RepertoireRoute.self) { route in
            switch route {
            case .family(let key):
                if let family = families.first(where: { $0.key == key }) {
                    FamilyGamesView(family: family, profile: profile)
                }
            }
        }
    }

    private enum RepertoireRoute: Hashable { case family(String) }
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
            if let subtitle = family.subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Text("\(family.wins)W").foregroundStyle(.green)
                Text("\(family.draws)D").foregroundStyle(.secondary)
                Text("\(family.losses)L").foregroundStyle(.red)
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
                NavigationLink(value: GameRoute.review(profile.id, game.id)) {
                    GameRow(game: game, profile: profile)
                }
            }
        }
        .navigationTitle(family.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
