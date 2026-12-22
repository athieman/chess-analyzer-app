import SwiftUI

/// Pre-game scouting: download an opponent's recent games (no account is
/// added) and summarize their repertoire, results, and color splits — a
/// one-screen prep sheet built from the same aggregation the account pages
/// use. Openings drill into their games for review (in memory only), and
/// the Deep scout section optionally runs the engine over the last 25.
struct ScoutingView: View {
    @EnvironmentObject private var model: AppModel
    @State private var platform: Platform = .chesscom
    @State private var username = ""
    @State private var busy = false
    @State private var error: String?
    @State private var report: Report?
    /// Deep-scout state: the on-demand engine run over the opponent's recent
    /// games and its aggregate summary.
    @State private var analysisTask: Task<Void, Never>?
    @State private var analysisRunning = false
    @State private var analysisDone = 0
    @State private var analysisTotal = 0
    @State private var scoutAnalysis: ScoutAnalysis.Summary?
    /// The games the Deep scout run analyzed, newest first — listed under
    /// the summary and reviewable in place. Their analyses are also stored
    /// (the same cache a real account would use), so a review opens
    /// instantly instead of re-running the engine.
    @State private var analyzedGames: [(game: GameRecord, analysis: GameAnalysis)] = []

    /// Everything the summary screen shows, computed once per scout.
    struct Report {
        /// The handle the games were fetched for (results are computed
        /// from this player's perspective).
        var username: String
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
                    ForEach(Platform.allCases.filter { $0 != .imported && $0 != .play }) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                .pickerStyle(.segmented)
                TextField(platform == .lichess ? "e.g. doctoroyale" : "e.g. magnuscarlsen", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit { scout() }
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

                Section("By Color") {
                    colorRow(label: "As White", split: report.asWhite)
                    colorRow(label: "As Black", split: report.asBlack)
                }

                Section("Their Repertoire (Top Openings)") {
                    if report.families.isEmpty {
                        Text("Not enough games to summarize.").foregroundStyle(.secondary)
                    }
                    ForEach(report.families.prefix(10)) { family in
                        // Value route: the root-registered destinations resolve
                        // it; the games come from the in-memory scout session.
                        NavigationLink(value: GameRoute.scoutFamily(family.key)) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(family.title)
                                .font(.subheadline.weight(.semibold))
                            if let dominant = family.dominantOpening,
                               dominant != family.title,
                               !family.title.hasPrefix(dominant) {
                                Text(family.dominantOpeningCount == family.games.count
                                     ? "All \(dominant)"
                                     : "Mostly \(dominant)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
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
                }

                Section("Deep Scout") {
                    if let summary = scoutAnalysis {
                        if let acc = summary.avgAccuracy {
                            HStack {
                                Text("Average accuracy")
                                Spacer()
                                Text(String(format: "%.1f%%", acc)).foregroundStyle(.secondary)
                            }
                        }
                        if let rate = summary.mistakeBlunderRate {
                            HStack {
                                Text("Mistakes + blunders")
                                Spacer()
                                Text(String(format: "%.1f%% of moves", rate)).foregroundStyle(.secondary)
                            }
                        }
                        HStack {
                            Text("Blunders")
                            Spacer()
                            Text("\(summary.blunders)").foregroundStyle(.secondary)
                        }
                        ForEach(summary.phases) { phase in
                            HStack {
                                Text(phase.name)
                                Spacer()
                                Text(String(format: "%.1f%% bad · %d moves",
                                            phase.mistakeBlunderRate, phase.moves))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text("From their most recent \(summary.gamesAnalyzed) games.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if analysisRunning {
                        ProgressView(value: Double(analysisDone), total: Double(max(analysisTotal, 1)))
                        Text("Analyzing \(analysisDone) of \(analysisTotal) games…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Cancel", role: .destructive) {
                            analysisTask?.cancel()
                        }
                    } else {
                        Button {
                            analyzeOpponentGames()
                        } label: {
                            Label(scoutAnalysis == nil
                                  ? "Analyze their last \(min(25, report.games.count)) games"
                                  : "Re-run analysis",
                                  systemImage: "cpu")
                        }
                        .disabled(report.games.isEmpty)
                    }

                    Text("Runs the engine over their recent games at Quick speed — a few minutes for 25 games. Book moves are excluded from the rates; each game's analysis is cached on this device like every other game's.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if !analyzedGames.isEmpty {
                    Section("Analyzed Games") {
                        ForEach(Array(analyzedGames.enumerated()), id: \.element.game.id) { _, entry in
                            analyzedGameRow(entry)
                        }
                    }
                }
            }
        }
        .navigationTitle("Scout an Opponent")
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

    // MARK: Deep scout

    /// One analyzed game: the players, the result from the OPPONENT's
    /// perspective, and their accuracy/blunders in that game. Tapping opens
    /// the full review (the analysis is already cached, so it opens at
    /// once).
    @ViewBuilder
    private func analyzedGameRow(_ entry: (game: GameRecord, analysis: GameAnalysis)) -> some View {
        let game = entry.game
        let analysis = entry.analysis
        if let profile = model.scoutProfile() {
            NavigationLink {
                GameReviewView(game: game, profile: profile)
            } label: {
                rowContent(game: game, analysis: analysis, profile: profile)
            }
        } else {
            // No session: the row still shows the numbers, just not tappable.
            rowContent(game: game, analysis: analysis,
                       profile: PlayerProfile(platform: game.platform, username: "",
                                              addedAt: Date(), gameCount: 0))
        }
    }

    @ViewBuilder
    private func rowContent(game: GameRecord, analysis: GameAnalysis, profile: PlayerProfile) -> some View {
        let isBlack = game.color(of: profile.username) == "b"
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(Formatting.playerLine(game, profile: profile))
                    .font(.subheadline)
                    .lineLimit(1)
                ResultBadge(game: game, profileColor: game.color(of: profile.username))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let accuracy = isBlack ? analysis.accuracyBlack : analysis.accuracyWhite {
                    Text(String(format: "%.1f%%", accuracy))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                let counts = isBlack ? analysis.countsBlack : analysis.countsWhite
                if let blunders = counts["blunder"], blunders > 0 {
                    Text("\(blunders) blunder\(blunders == 1 ? "" : "s")")
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
            }
        }
        .padding(.vertical, 2)
    }

    /// Analyze the opponent's most recent games with the engine (Quick
    /// speed, capped at 25 — a prep-sheet budget, not an archive run) and
    /// aggregate the classifications. Runs off the main actor, game by
    /// game, cancellable.
    private func analyzeOpponentGames() {
        guard let report, !report.games.isEmpty else { return }
        let games = Array(report.games.prefix(25))
        let name = report.username
        analysisTotal = games.count
        analysisDone = 0
        scoutAnalysis = nil
        analyzedGames = []
        analysisRunning = true
        analysisTask = Task {
            var results: [(GameRecord, GameAnalysis)] = []
            for (index, game) in games.enumerated() {
                if Task.isCancelled { break }
                await MainActor.run { analysisDone = index }
                let analysis: GameAnalysis? = await Task.detached(priority: .userInitiated) {
                    try? analyzeGame(startFen: game.startFen, movesSan: game.pgnMoves,
                                     movetimeMs: 100, listener: NoopAnalysisListener())
                }.value
                guard let analysis else { continue }
                results.append((game, analysis))
                // Persist like every other analysis and list the game as it
                // completes (a cancelled run keeps what finished).
                await MainActor.run {
                    analyzedGames.append((game, analysis))
                    model.analysisStates[AppModel.analysisKey(game)] = .complete
                }
                // The analysis cache write goes straight to the store actor.
                try? await model.store.saveAnalysis(
                    platform: game.platform, username: name,
                    gameId: game.id, analysis: analysis)
            }
            // Aggregate off the main actor; only the assignment hops to it.
            let summary = results.isEmpty
                ? nil
                : ScoutAnalysis.summarize(results, username: name)
            await MainActor.run {
                analysisRunning = false
                if let summary { scoutAnalysis = summary }
            }
        }
    }

    // MARK: Scouting

    private func scout() {
        let name = username.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !busy else { return }
        busy = true
        error = nil
        report = nil
        Task {
            do {
                let fetched = try await fetchReport(platform: platform, username: name)
                report = fetched
                scoutAnalysis = nil
                analyzedGames = []
                // Keep the games for the drill-downs (family lists and
                // reviews) — in memory only, like the rest of scouting.
                model.scoutSession = AppModel.ScoutSession(
                    platform: platform, username: name, games: fetched.games)
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            busy = false
        }
    }

    /// Download the opponent's recent games and build the summary. The
    /// paging mirrors download-all but capped at 150 games — scouting is a
    /// prep sheet, not an archive.
    ///
    /// `nonisolated` on purpose: a View's methods are main-actor isolated,
    /// and this does real work — multi-hundred-MB archive downloads,
    /// JSON parsing of every month, and the opening/results aggregation
    /// over all 150 games. Off the main actor, the caller assigns the
    /// result to @State on the main actor.
    nonisolated private func fetchReport(platform: Platform, username: String) async throws -> Report {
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
        case .imported, .play:
            throw NSError(domain: "ChessAnalyzer", code: 7,
                          userInfo: [NSLocalizedDescriptionKey: "These games have no account to scout."])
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
            username: username,
            displayName: displayName,
            games: games,
            wins: wins, draws: draws, losses: losses, unknown: unknown,
            avgRating: avgRating,
            asWhite: colorSplit("w"),
            asBlack: colorSplit("b"),
            families: OpeningFamilies.build(games: games, username: username))
    }
}

/// The deep-scout run reports per-game progress only through its own loop;
/// the engine's per-move callback is unused here.
private final class NoopAnalysisListener: AnalysisProgressListener, @unchecked Sendable {
    func onProgress(completed: UInt32, total: UInt32) {}
}

