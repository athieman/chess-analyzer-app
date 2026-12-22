import SwiftUI

/// Pre-game scouting: download an opponent's recent games (no account is
/// added) and summarize their repertoire, results, and color splits — a
/// one-screen prep sheet built from the same aggregation the account pages
/// use. Analysis of the opponent's games is deliberately NOT part of v1:
/// the summary is instant and costs no engine time.
struct ScoutingView: View {
    @State private var platform: Platform = .chesscom
    @State private var username = ""
    @State private var busy = false
    @State private var error: String?
    @State private var report: Report?

    /// Everything the summary screen shows, computed once per scout.
    struct Report {
        var displayName: String
        var games: [GameRecord]
        var wins: Int
        var draws: Int
        var losses: Int
        var unknown: Int
        var avgRating: Int?
        var asWhite: (wins: Int, draws: Int, losses: Int, total: Int)
        var asBlack: (wins: Int, draws: Int, losses: Int, total: Int)
        var families: [OpeningFamily]
    }

    var body: some View {
        Form {
            Section("Opponent") {
                Picker("Platform", selection: $platform) {
                    ForEach(Platform.allCases.filter { $0 != .imported }) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                .pickerStyle(.segmented)
                TextField(platform == .lichess ? "e.g. doctoroyale" : "e.g. magnuscarlsen", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    scout()
                } label: {
                    Label(busy ? "Scouting…" : "Scout", systemImage: "binoculars")
                }
                .disabled(busy || username.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if let error {
                Section {
                    Text(error).font(.subheadline).foregroundStyle(.red)
                }
            }

            if let report {
                Section(report.displayName) {
                    HStack {
                        Text("Recent games")
                        Spacer()
                        Text("\(report.games.count)").foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        Text("\(report.wins)W").foregroundStyle(.green)
                        Text("\(report.draws)D").foregroundStyle(.secondary)
                        Text("\(report.losses)L").foregroundStyle(.red)
                        if report.unknown > 0 {
                            Text("\(report.unknown) ?").foregroundStyle(.secondary)
                        }
                        Spacer()
                        if report.wins + report.draws + report.losses > 0 {
                            Text("\(Int((Double(report.wins) / Double(max(1, report.wins + report.draws + report.losses)) * 100).rounded()))% wins")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                        }
                    }
                    .font(.caption)
                    if let avgRating = report.avgRating {
                        HStack {
                            Text("Average rating")
                            Spacer()
                            Text("\(avgRating)").foregroundStyle(.secondary)
                        }
                    }
                }

                Section("By color") {
                    colorRow(label: "As White", split: report.asWhite)
                    colorRow(label: "As Black", split: report.asBlack)
                }

                Section("Their repertoire (top openings)") {
                    if report.families.isEmpty {
                        Text("Not enough games to summarize.").foregroundStyle(.secondary)
                    }
                    ForEach(report.families.prefix(10)) { family in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(family.title)
                                .font(.subheadline.weight(.semibold))
                            HStack(spacing: 8) {
                                Text("\(family.games.count) games")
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

                Section {
                    Text("From their most recent games. Wins/losses are from the opponent's perspective; no analysis is run.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Scout an opponent")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func colorRow(label: String, split: (wins: Int, draws: Int, losses: Int, total: Int)) -> some View {
        HStack {
            Text(label)
            Spacer()
            if split.total > 0 {
                Text("\(split.wins)W \(split.draws)D \(split.losses)L")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            } else {
                Text("—").foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Scouting

    private func scout() {
        let name = username.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        busy = true
        error = nil
        report = nil
        Task {
            do {
                report = try await fetchReport(platform: platform, username: name)
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            busy = false
        }
    }

    /// Download the opponent's recent games and build the summary. The
    /// paging mirrors download-all but capped at 150 games — scouting is a
    /// prep sheet, not an archive.
    private func fetchReport(platform: Platform, username: String) async throws -> Report {
        let games: [GameRecord]
        let displayName: String
        switch platform {
        case .lichess:
            let service = LichessService()
            guard let info = try await service.profile(username: username) else {
                throw LichessService.ServiceError.notFound(username)
            }
            displayName = info.name
            var collected: [GameRecord] = []
            var cursor = Date()
            var emptyPages = 0
            while emptyPages < 2, collected.count < 150, cursor > Date(timeIntervalSince1970: 0) + 86_400 * 30 {
                let page = try await service.fetchGames(username: username, since: cursor, max: 100)
                collected.append(contentsOf: page)
                if page.isEmpty {
                    emptyPages += 1
                } else if let oldest = page.compactMap(\.endTime).min() {
                    cursor = oldest.addingTimeInterval(-1)
                } else {
                    break
                }
            }
            games = Array(collected.prefix(150))
        case .chesscom:
            let service = ChessComService()
            guard let info = try await service.profile(username: username) else {
                throw ChessComService.ServiceError.notFound(username)
            }
            displayName = info.name
            games = try await service.fetchRecent(username: username, count: 150)
        case .imported:
            throw NSError(domain: "ChessAnalyzer", code: 7,
                          userInfo: [NSLocalizedDescriptionKey: "Imported games have no account."])
        }

        // Results and families from the OPPONENT's perspective: the account
        // name in these helpers IS the scouted player.
        let wins = games.count { GameResults.isWin($0, username: username) }
        let draws = games.count { GameResults.isDraw($0, username: username) }
        let losses = games.count { GameResults.isLoss($0, username: username) }
        let unknown = games.count - wins - draws - losses
        let ratings = games.compactMap { GameResults.rating($0, username: username) }
        let avgRating = ratings.isEmpty ? nil : Int((Double(ratings.reduce(0, +)) / Double(ratings.count)).rounded())

        func colorSplit(_ color: String) -> (wins: Int, draws: Int, losses: Int, total: Int) {
            let mine = games.filter { GameResults.color($0, username: username) == color }
            return (
                mine.count { GameResults.isWin($0, username: username) },
                mine.count { GameResults.isDraw($0, username: username) },
                mine.count { GameResults.isLoss($0, username: username) },
                mine.count)
        }

        return Report(
            displayName: displayName,
            games: games,
            wins: wins, draws: draws, losses: losses, unknown: unknown,
            avgRating: avgRating,
            asWhite: colorSplit("w"),
            asBlack: colorSplit("b"),
            families: OpeningFamilies.build(games: games, username: username))
    }
}