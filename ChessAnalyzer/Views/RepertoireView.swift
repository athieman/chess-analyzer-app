import SwiftUI

/// The player's openings, aggregated from the account's games: each row is
/// an opening family (grouped by the first two moves, named when the
/// opening table recognizes it) with the player's W/D/L in it. Tapping a
/// family drills into its games.
struct RepertoireView: View {
    @EnvironmentObject private var model: AppModel
    let profile: PlayerProfile

    /// Grouping lives in `OpeningFamilies` (Logic/) so it is unit-tested.
    /// The result is computed OFF the main thread and cached: on a
    /// 30,000-game account, rebuilding the families on every render pinned
    /// the main thread long enough for iOS to watchdog-kill the app
    /// (0x8BADF00D — the deep scout's per-game publishes re-render the
    /// view constantly). The cache only rebuilds when the game list's
    /// shape actually changes.
    @State private var cachedFamilies: [OpeningFamily] = []
    @State private var familiesComputed = false

    /// Cheap identity for the account's game list: count plus sampled ids.
    private var familiesKey: String {
        let games = model.games[profile.id] ?? []
        let middle = games.isEmpty ? "-" : games[games.count / 2].id
        return "\(games.count)|\(games.first?.id ?? "-")|\(middle)|\(games.last?.id ?? "-")"
    }

    private var families: [OpeningFamily] { cachedFamilies }

    var body: some View {
        List {
            if families.isEmpty {
                if familiesComputed {
                    Text("Analyze or download games first — the repertoire builds from your game history.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Grouping openings…")
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(families, id: \.key) { family in
                // Closure-form link with the family captured directly: the
                // value-based form registered its destination on this pushed
                // view and the drill-down push silently went nowhere.
                NavigationLink {
                    OpeningFamilyGamesView(family: family, profile: profile)
                } label: {
                    FamilyRow(family: family)
                }
            }
        }
        .navigationTitle("Repertoire")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: familiesKey) {
            let games = model.games[profile.id] ?? []
            let username = profile.username
            let built = await Task.detached(priority: .userInitiated) {
                OpeningFamilies.build(games: games, username: username)
            }.value
            cachedFamilies = built
            familiesComputed = true
        }
    }
}

private struct FamilyRow: View {
    let family: OpeningFamily

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(family.title)
                        .font(.subheadline.weight(.semibold))
                    // Fallback titles ("1...d5") say what the family
                    // contains: the dominant named opening among its games.
                    // Already-named families ("Sicilian Defense as Black")
                    // suppress the caption when the dominant name is part
                    // of the title.
                    if let dominant = family.dominantOpening,
                       dominant != family.title,
                       !family.title.hasPrefix(dominant) {
                        Text(family.dominantOpeningCount == family.games.count
                             ? "All \(dominant)"
                             : "Mostly \(dominant)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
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

/// The games in one opening family, newest first. Shared by the account
/// repertoire and the scout screen's drill-downs.
struct OpeningFamilyGamesView: View {
    let family: OpeningFamily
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
