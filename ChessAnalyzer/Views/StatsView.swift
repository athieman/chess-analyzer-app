import SwiftUI
import Charts

/// The account's performance dashboard: rating over time, overall and
/// per-color records, and the openings the player actually faces. All
/// computed locally from the downloaded games.
struct StatsView: View {
    @EnvironmentObject private var model: AppModel
    let profile: PlayerProfile

    private var games: [GameRecord] {
        // Newest last for the chart; the rest filter on this order too.
        (model.games[profile.id] ?? []).reversed()
    }

    private var wins: Int { games.count { GameResults.isWin($0, username: profile.username) } }
    private var draws: Int { games.count { GameResults.isDraw($0, username: profile.username) } }
    private var losses: Int { games.count { GameResults.isLoss($0, username: profile.username) } }

    private struct RatingPoint: Identifiable {
        let id = UUID()
        let date: Date
        let rating: Int
    }

    /// The player's rating over time, sampled to at most 400 points so the
    /// chart stays smooth on huge histories.
    private var ratingPoints: [RatingPoint] {
        let rated = games.compactMap { game -> RatingPoint? in
            guard let rating = GameResults.rating(game, username: profile.username),
                  let end = game.endTime else { return nil }
            return RatingPoint(date: end, rating: rating)
        }
        guard rated.count > 400 else { return rated }
        let step = Double(rated.count) / 400
        return (0..<400).map { rated[Int(Double($0) * step)] }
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

    private var colorRecords: [ColorRecord] {
        func record(color: String, label: String) -> ColorRecord {
            let mine = games.filter { GameResults.color($0, username: profile.username) == color }
            return ColorRecord(
                label: label,
                wins: mine.count { GameResults.isWin($0, username: profile.username) },
                draws: mine.count { GameResults.isDraw($0, username: profile.username) },
                losses: mine.count { GameResults.isLoss($0, username: profile.username) })
        }
        return [record(color: "w", label: "As White"), record(color: "b", label: "As Black")]
    }

    private struct OpeningStat: Identifiable {
        let id = UUID()
        let name: String
        let games: Int
        let wins: Int
        let losses: Int
    }

    /// The most common openings, from the player's perspective: White
    /// games name their opening the classical way; Black games are
    /// classified by the player's own first move (the opponent's opening
    /// is not the player's), with the color in the grouping key so facing
    /// and playing an opening stay separate rows.
    private var openingStats: [OpeningStat] {
        var counts: [String: (title: String, wins: Int, losses: Int, total: Int)] = [:]
        for game in games {
            let moves = Array(game.pgnMoves.prefix(8))
            // Fewer plies than the opening minimum: not an opening yet.
            guard moves.count >= OpeningNames.minimumPlies else { continue }
            let color = GameResults.color(game, username: profile.username) ?? "w"
            let opening = OpeningNames.playerOpening(moves: moves, color: color)
            var entry = counts[opening.key] ?? (title: opening.title, wins: 0, losses: 0, total: 0)
            entry.total += 1
            if GameResults.isWin(game, username: profile.username) { entry.wins += 1 }
            if GameResults.isLoss(game, username: profile.username) { entry.losses += 1 }
            counts[opening.key] = entry
        }
        return counts.map { _, entry in
            OpeningStat(
                name: entry.title,
                games: entry.total, wins: entry.wins, losses: entry.losses)
        }
        .sorted { $0.games > $1.games }
        .prefix(8)
        .map { $0 }
    }

    var body: some View {
        List {
            Section("Record") {
                HStack(spacing: 0) {
                    statTile("Games", "\(games.count)", nil)
                    statTile("Wins", "\(wins)", .green)
                    statTile("Draws", "\(draws)", .secondary)
                    statTile("Losses", "\(losses)", .red)
                }
                if wins + losses + draws > 0 {
                    Text("\(Int((Double(wins) / Double(wins + draws + losses) * 100).rounded()))% wins")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !ratingPoints.isEmpty {
                Section("Rating") {
                    Chart(ratingPoints) { point in
                        LineMark(x: .value("Date", point.date), y: .value("Rating", point.rating))
                            .foregroundStyle(Theme.accent)
                            .interpolationMethod(.monotone)
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .frame(height: 180)
                }
            }

            Section("By color") {
                ForEach(colorRecords) { record in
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

            if !openingStats.isEmpty {
                Section("Openings") {
                    ForEach(openingStats) { stat in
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
