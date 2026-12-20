import SwiftUI

struct GameListView: View {
    @EnvironmentObject private var model: AppModel
    let profile: PlayerProfile

    @State private var confirmingDownloadAll = false
    /// The expanded month in the accordion; months start collapsed.
    @State private var expandedMonth: String? = nil
    /// Opponent (or player) name filter from the search bar.
    @State private var searchQuery = ""
    /// Result filter toggled by the W/D/L/? stat pills.
    @State private var resultFilter: ResultFilter? = nil

    private enum ResultFilter: Hashable { case wins, draws, losses, other }

    private var games: [GameRecord] {
        model.games[profile.id] ?? []
    }

    /// Games matching the search text (the opponent's name, case-insensitive
    /// substring). When the profile player's side can't be determined from a
    /// record, either name matches.
    private var searchedGames: [GameRecord] {
        let query = searchQuery.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return games }
        return games.filter { opponentName(of: $0).lowercased().contains(query) }
    }

    /// The searched games narrowed by the active result filter — what the
    /// month groups list.
    private var filteredGames: [GameRecord] {
        searchedGames.filter(matchesResultFilter)
    }

    /// The player the profile faced in this game.
    private func opponentName(of game: GameRecord) -> String {
        switch game.color(of: profile.username) {
        case "w": return game.black
        case "b": return game.white
        default: return "\(game.white) \(game.black)"
        }
    }

    private func matchesResultFilter(_ game: GameRecord) -> Bool {
        switch resultFilter {
        case .wins: return isWin(game)
        case .draws: return isDraw(game)
        case .losses: return isLoss(game)
        case .other: return !isWin(game) && !isDraw(game) && !isLoss(game)
        case nil: return true
        }
    }

    private func isWin(_ game: GameRecord) -> Bool {
        guard let color = game.color(of: profile.username) else { return false }
        return (game.result == .whiteWin && color == "w") || (game.result == .blackWin && color == "b")
    }

    private func isDraw(_ game: GameRecord) -> Bool {
        game.result == .draw && game.color(of: profile.username) != nil
    }

    private func isLoss(_ game: GameRecord) -> Bool {
        guard let color = game.color(of: profile.username) else { return false }
        return (game.result == .blackWin && color == "w") || (game.result == .whiteWin && color == "b")
    }

    private func toggleResultFilter(_ filter: ResultFilter) {
        withAnimation(.default) {
            resultFilter = resultFilter == filter ? nil : filter
        }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    statsLine
                    HStack(alignment: .firstTextBaseline) {
                        // Sync only; the (destructive-feeling) full-archive
                        // download lives in the toolbar menu so the two can
                        // never be confused.
                        Button {
                            Task { await model.syncProfile(profile) }
                        } label: {
                            Label("Check for new games", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(isBusy)

                        if isDownloadRunning {
                            Button("Cancel download", role: .destructive) {
                                model.cancelDownloadAll(profile)
                            }
                        }
                        Spacer()
                        Text("\(filteredGames.count) games")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .font(.subheadline)

                    // Full-archive download progress under the Cancel button.
                    if case .downloading(let fraction, let downloaded) = model.syncStates[profile.id] {
                        VStack(alignment: .leading, spacing: 4) {
                            ProgressView(value: fraction)
                            Text("Downloading… \(downloaded) games · \(Int(fraction * 100))%")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            // Games grouped by month, newest first; months are collapsed
            // until the user picks one (one open at a time).
            Section {
                if filteredGames.isEmpty, !searchQuery.isEmpty || resultFilter != nil {
                    Text(searchQuery.isEmpty
                         ? "No games match this result."
                         : "No games match “\(searchQuery.trimmingCharacters(in: .whitespaces))”.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(groupedGames, id: \.header) { group in
                    Button {
                        withAnimation(.default) {
                            expandedMonth = expandedMonth == group.header ? nil : group.header
                        }
                    } label: {
                        HStack {
                            Text(group.header.uppercased())
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(group.games.count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Image(systemName: expandedMonth == group.header ? "chevron.up" : "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if expandedMonth == group.header {
                        ForEach(group.games) { game in
                            NavigationLink(value: GameRoute.review(profile.id, game.id)) {
                                GameRow(game: game, profile: profile)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(profile.displayName ?? profile.username)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchQuery, placement: .navigationBarDrawer(displayMode: .automatic),
                    prompt: "Search by opponent name")
        // A single month needs no tapping: expand it automatically, whether
        // it is already loaded or still arriving.
        .onAppear { expandIfSingleMonth() }
        .onChange(of: games.count) { _ in expandIfSingleMonth() }
        .onChange(of: searchQuery) { _ in expandIfSingleMonth() }
        .onChange(of: resultFilter) { _ in expandIfSingleMonth() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        Task { await model.syncProfile(profile) }
                    } label: {
                        Label("Check for new games", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(isBusy)

                    Button {
                        confirmingDownloadAll = true
                    } label: {
                        Label("Download all games…", systemImage: "square.and.arrow.down")
                    }
                    .disabled(isBusy)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .refreshable {
            await model.syncProfile(profile)
        }
        .confirmationDialog(
            "Download every game for \(profile.username)?",
            isPresented: $confirmingDownloadAll,
            titleVisibility: .visible
        ) {
            Button("Download all") { model.downloadAll(profile) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This walks the full archive and can take a while. Progress is shown on the account row; you can cancel at any time.")
        }
    }

    /// Games bucketed by calendar month (newest month first), preserving the
    /// newest-first order within each bucket. Games without an end time
    /// collect under "Undated" at the bottom.
    private var groupedGames: [(header: String, games: [GameRecord])] {
        let calendar = Calendar.current
        var buckets: [Date: [GameRecord]] = [:]
        var undated: [GameRecord] = []
        for game in filteredGames {
            guard let end = game.endTime else {
                undated.append(game)
                continue
            }
            let key = calendar.date(from: calendar.dateComponents([.year, .month], from: end)) ?? end
            buckets[key, default: []].append(game)
        }
        var result = buckets
            .sorted { $0.key > $1.key }
            .map { (Self.monthFormatter.string(from: $0.key), $0.value) }
        if !undated.isEmpty {
            result.append(("Undated", undated))
        }
        return result
    }

    private static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMMM yyyy"
        return formatter
    }()

    private func expandIfSingleMonth() {
        if expandedMonth == nil, groupedGames.count == 1 {
            expandedMonth = groupedGames[0].header
        }
    }

    private var isBusy: Bool {
        if case .syncing = model.syncStates[profile.id] { return true }
        return isDownloadRunning
    }

    private var isDownloadRunning: Bool {
        if case .downloading = model.syncStates[profile.id] { return true }
        return false
    }

    @ViewBuilder
    private var statsLine: some View {
        HStack(spacing: 10) {
            // Tapping a pill filters the list to that result (tap again to
            // clear).
            StatPill(text: "\(profileColorWins)W", color: .green,
                     selected: resultFilter == .wins) { toggleResultFilter(.wins) }
            StatPill(text: "\(profileColorDraws)D", color: .secondary,
                     selected: resultFilter == .draws) { toggleResultFilter(.draws) }
            StatPill(text: "\(profileColorLosses)L", color: .red,
                     selected: resultFilter == .losses) { toggleResultFilter(.losses) }
            // Games whose result the app could not classify (in-progress or
            // exotic variant ends) keep W+D+L honest: they always sum to the
            // total with this bucket.
            if profileColorOther > 0 {
                StatPill(text: "\(profileColorOther)?", color: .secondary,
                         selected: resultFilter == .other) { toggleResultFilter(.other) }
            }
            Spacer()
        }
    }

    /// Games not counted as a win, draw, or loss.
    private var profileColorOther: Int {
        max(0, searchedGames.count - profileColorWins - profileColorDraws - profileColorLosses)
    }

    // The profile's own W/D/L among the searched games. The count follows
    // the search text but NOT the result filter: the pills toggle that
    // filter themselves, and their counts must stay switchable.
    private var profileColorWins: Int { searchedGames.filter(isWin).count }
    private var profileColorDraws: Int { searchedGames.filter(isDraw).count }
    private var profileColorLosses: Int { searchedGames.filter(isLoss).count }
}

private struct StatPill: View {
    let text: String
    let color: Color
    /// Highlighted ring while this pill's filter is active.
    var selected = false
    var action: (() -> Void)? = nil

    var body: some View {
        Text(text)
            .font(.caption.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color == .secondary ? Color.primary : color)
            .overlay(
                Capsule().stroke(selected ? Theme.accent : Color.clear, lineWidth: 1.5)
            )
            .contentShape(Capsule())
            .onTapGesture { action?() }
            .accessibilityAddTraits(action == nil ? [] : .isButton)
    }
}

private struct GameRow: View {
    @EnvironmentObject private var model: AppModel
    let game: GameRecord
    let profile: PlayerProfile

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(Formatting.playerLine(game, profile: profile))
                    .font(.subheadline)
                    .lineLimit(1)
                Text(Formatting.dateLine(game))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                ResultBadge(game: game, profileColor: game.color(of: profile.username))
                analysisBadge
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var analysisBadge: some View {
        switch model.analysisState(for: game) {
        case .none:
            Text("Not analyzed")
                .font(.caption2)
                .foregroundStyle(.secondary)
        case .running(let fraction):
            HStack(spacing: 4) {
                ProgressView(value: fraction).controlSize(.small).frame(width: 40)
                Text("\(Int(fraction * 100))%").font(.caption2).foregroundStyle(.secondary)
            }
        case .complete:
            // Accuracy is loaded lazily by the review view; show a checkmark.
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(.green)
                .font(.caption)
        case .failed(let message):
            Text(message).font(.caption2).foregroundStyle(.red).lineLimit(1)
        }
    }
}