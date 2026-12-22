import SwiftUI
import Charts

/// The account's performance dashboard: rating over time, overall and
/// per-color records, and the openings the player actually faces. All
/// computed locally from the downloaded games.
struct StatsView: View {
    @EnvironmentObject private var model: AppModel
    let profile: PlayerProfile

    private struct RatingPoint: Identifiable {
        let id = UUID()
        let date: Date
        let rating: Int
    }

    private struct ColorRecord: Identifiable {
        let id = UUID()
        let label: String
        let wins: Int
        let draws: Int
        let losses: Int
        var total: Int { wins + draws + losses }
        var winRate: Double { total == 0 ? 0 : Double(wins) / Double(total) * 100 }
    }

    private struct OpeningStat: Identifiable {
        let id = UUID()
        let name: String
        let games: Int
        let wins: Int
        let losses: Int
    }

    /// Everything the dashboard shows, computed OFF the main thread and
    /// cached: on a 30,000-game account, recomputing all of it on every
    /// render pinned the main thread long enough for iOS to watchdog-kill
    /// the app (0x8BADF00D). The snapshot only rebuilds when the game
    /// list's shape actually changes — not on every model publish.
    private struct StatsSnapshot {
        var total = 0
        var wins = 0
        var draws = 0
        var losses = 0
        var ratingPoints: [RatingPoint] = []
        var colorRecords: [ColorRecord] = []
        var openingStats: [OpeningStat] = []
    }
    @State private var snapshot = StatsSnapshot()

    /// Cheap identity for the account's game list: count plus sampled ids.
    private var statsKey: String {
        let games = model.games[profile.id] ?? []
        let middle = games.isEmpty ? "-" : games[games.count / 2].id
        return "\(games.count)|\(games.first?.id ?? "-")|\(middle)|\(games.last?.id ?? "-")"
    }

    var body: some View {
        List {
            Section("Record") {
                HStack(spacing: 0) {
                    statTile("Games", "\(snapshot.total)", nil)
                    statTile("Wins", "\(snapshot.wins)", .green)
                    statTile("Draws", "\(snapshot.draws)", .secondary)
                    statTile("Losses", "\(snapshot.losses)", .red)
                }
                if snapshot.wins + snapshot.losses + snapshot.draws > 0 {
                    Text("\(Int((Double(snapshot.wins) / Double(snapshot.wins + snapshot.draws + snapshot.losses) * 100).rounded()))% wins")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !snapshot.ratingPoints.isEmpty {
                Section("Rating") {
                    Chart(snapshot.ratingPoints) { point in
                        LineMark(x: .value("Date", point.date), y: .value("Rating", point.rating))
                            .foregroundStyle(Theme.accent)
                            .interpolationMethod(.monotone)
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .frame(height: 180)
                }
            }

            Section("By color") {
                ForEach(snapshot.colorRecords) { record in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(record.label)
                                .font(.subheadline)
                            Spacer()
                            Text("\(record.total) games")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 8) {
                            Text("\(record.wins)W").foregroundStyle(.green)
                            Text("\(record.draws)D").foregroundStyle(.secondary)
                            Text("\(record.losses)L").foregroundStyle(.red)
                            Spacer()
                            Text("\(Int(record.winRate.rounded()))%")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                        }
                        .font(.caption)
                        ProgressView(value: record.winRate / 100)
                            .tint(Theme.accent)
                    }
                    .padding(.vertical, 2)
                }
            }

            if !snapshot.openingStats.isEmpty {
                Section("Openings") {
                    ForEach(snapshot.openingStats) { stat in
                        HStack {
                            Text(stat.name)
                                .font(.subheadline)
                                .lineLimit(1)
                            Spacer()
                            Text("\(stat.games)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("\(stat.wins)W \(stat.losses)L")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Stats")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: statsKey) {
            // Newest last for the chart and the aggregations.
            let games = Array((model.games[profile.id] ?? []).reversed())
            let username = profile.username
            let built = await Task.detached(priority: .userInitiated) {
                Self.compute(games: games, username: username)
            }.value
            snapshot = built
        }
    }

    /// The whole dashboard's aggregation, as a pure function of the
    /// account's games (newest last) and the player's handle.
    private static func compute(games: [GameRecord], username: String) -> StatsSnapshot {
        var s = StatsSnapshot()
        s.total = games.count
        for game in games {
            if GameResults.isWin(game, username: username) { s.wins += 1 }
            else if GameResults.isDraw(game, username: username) { s.draws += 1 }
            else if GameResults.isLoss(game, username: username) { s.losses += 1 }
        }

        // Rating over time, sampled to at most 400 points so the chart
        // stays smooth on huge histories.
        let rated = games.compactMap { game -> RatingPoint? in
            guard let rating = GameResults.rating(game, username: username),
                  let end = game.endTime else { return nil }
            return RatingPoint(date: end, rating: rating)
        }
        if rated.count > 400 {
            let step = Double(rated.count) / 400
            s.ratingPoints = (0..<400).map { rated[Int(Double($0) * step)] }
        } else {
            s.ratingPoints = rated
        }

        func record(color: String, label: String) -> ColorRecord {
            let mine = games.filter { GameResults.color($0, username: username) == color }
            return ColorRecord(
                label: label,
                wins: mine.count { GameResults.isWin($0, username: username) },
                draws: mine.count { GameResults.isDraw($0, username: username) },
                losses: mine.count { GameResults.isLoss($0, username: username) })
        }
        s.colorRecords = [record(color: "w", label: "As White"),
                          record(color: "b", label: "As Black")]

        // The most common openings, from the player's perspective: White
        // games name their opening the classical way; Black games are
        // classified by the player's own first move (the opponent's
        // opening is not the player's), with the color in the grouping
        // key so facing and playing an opening stay separate rows.
        var counts: [String: (title: String, wins: Int, losses: Int, total: Int)] = [:]
        for game in games {
            let moves = Array(game.pgnMoves.prefix(8))
            let color = GameResults.color(game, username: username) ?? "w"
            // Fewer plies than the opening minimum (the player's second
            // move): not an opening yet.
            guard moves.count >= OpeningNames.minimumPlies(playerColor: color) else { continue }
            let opening = OpeningNames.playerOpening(moves: moves, color: color)
            var entry = counts[opening.key] ?? (title: opening.title, wins: 0, losses: 0, total: 0)
            entry.total += 1
            if GameResults.isWin(game, username: username) { entry.wins += 1 }
            if GameResults.isLoss(game, username: username) { entry.losses += 1 }
            counts[opening.key] = entry
        }
        s.openingStats = counts.map { _, entry in
            OpeningStat(name: entry.title, games: entry.total,
                        wins: entry.wins, losses: entry.losses)
        }
        .sorted { $0.games > $1.games }
        .prefix(8)
        .map { $0 }

        return s
    }

    private func statTile(_ label: String, _ value: String, _ color: Color?) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title3.weight(.bold))
                .foregroundStyle(color ?? .primary)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
