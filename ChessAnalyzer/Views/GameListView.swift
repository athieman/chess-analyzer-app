import SwiftUI

struct GameListView: View {
    @EnvironmentObject private var model: AppModel
    let profile: PlayerProfile

    /// The expanded month in the accordion; months start collapsed.
    @State private var expandedMonth: String? = nil
    /// Opponent (or player) name filter from the search bar.
    @State private var searchQuery = ""
    /// Result filter toggled by the W/D/L/? stat pills.
    @State private var resultFilter: ResultFilter? = nil
    /// Speed (time-control) and date-range filters from the filter menus.
    @State private var speedFilter: TimeControlCategory? = nil
    @State private var dateFilter: DateRangeFilter? = nil
    /// PGN/CSV export: the finished file waiting in the share sheet.
    @State private var exportFileURL: URL?
    /// The analyze-all queue was interrupted last time the app ran (killed
    /// or suspended mid-queue); offer to resume it.
    @State private var showResumeBanner = false

    private enum ExportKind { case pgn, csv }

    private func export(kind: ExportKind) {
        let games = model.games[profile.id] ?? []
        Task.detached(priority: .userInitiated) {
            let name = kind == .pgn ? "chess-reviewer-games.pgn" : "chess-reviewer-games.csv"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            let data: Data
            if kind == .pgn {
                data = ExportBuilder.pgnCollection(for: games).data(using: .utf8) ?? Data()
            } else {
                data = ExportBuilder.csv(for: games, username: profile.username).data(using: .utf8) ?? Data()
            }
            try? data.write(to: url, options: .atomic)
            await MainActor.run { exportFileURL = url }
        }
    }

    private enum ResultFilter: Hashable { case wins, draws, losses, other }

    /// Date-range filter options (on the game's end time).
    private enum DateRangeFilter: String, CaseIterable, Identifiable {
        case last30 = "Last 30 days"
        case last90 = "Last 90 days"
        case thisYear = "This year"
        var id: String { rawValue }

        func matches(_ game: GameRecord, now: Date = Date()) -> Bool {
            guard let end = game.endTime else { return false }
            let calendar = Calendar(identifier: .gregorian)
            switch self {
            case .last30: return end >= now.addingTimeInterval(-30 * 86_400)
            case .last90: return end >= now.addingTimeInterval(-90 * 86_400)
            case .thisYear:
                return calendar.component(.year, from: end)
                    == calendar.component(.year, from: now)
            }
        }
    }

    /// Memoised stats and month groups. A big account holds tens of
    /// thousands of games; filtering, the W/D/L counts, and month bucketing
    /// used to re-run on EVERY body evaluation — every search keystroke and
    /// every analysis publish while a review runs. The snapshot is keyed on
    /// the inputs and only recomputed when one actually changes.
    private struct StatsSnapshot {
        var key: String = ""
        var wins = 0
        var draws = 0
        var losses = 0
        var other = 0
        var filteredCount = 0
        var groups: [(header: String, games: [GameRecord])] = []
    }
    @State private var snapshot = StatsSnapshot()

    private var games: [GameRecord] {
        model.games[profile.id] ?? []
    }

    /// Cheap identity for the inputs the snapshot depends on: the game list's
    /// shape (count plus first/middle/last ids — sampling the middle catches
    /// a sync that replaces a record without changing the count), the query,
    /// and the result filter.
    private var snapshotKey: String {
        let games = self.games
        let filter = resultFilter.map { String(describing: $0) } ?? "-"
        let middle = games.isEmpty ? "-" : games[games.count / 2].id
        let speed = speedFilter?.rawValue ?? "-"
        let date = dateFilter?.rawValue ?? "-"
        return "\(games.count)|\(games.first?.id ?? "-")|\(middle)|\(games.last?.id ?? "-")|\(searchQuery)|\(filter)|\(speed)|\(date)"
    }

    /// Recompute the snapshot from the current inputs. Called on appear and
    /// whenever the snapshot key changes — never during body evaluation.
    private func refreshSnapshot() {
        let games = self.games
        let query = searchQuery.trimmingCharacters(in: .whitespaces).lowercased()
        var scoped = query.isEmpty
            ? games
            : games.filter { opponentName(of: $0).lowercased().contains(query) }
        if let speedFilter {
            scoped = scoped.filter { TimeControlCategory.category(of: $0) == speedFilter }
        }
        if let dateFilter {
            scoped = scoped.filter { dateFilter.matches($0) }
        }
        var snapshot = StatsSnapshot(key: snapshotKey)
        snapshot.wins = scoped.filter(isWin).count
        snapshot.draws = scoped.filter(isDraw).count
        snapshot.losses = scoped.filter(isLoss).count
        snapshot.other = max(0, scoped.count - snapshot.wins - snapshot.draws - snapshot.losses)
        let filtered = resultFilter == nil ? scoped : scoped.filter(matchesResultFilter)
        snapshot.filteredCount = filtered.count
        snapshot.groups = bucketByMonth(filtered)
        self.snapshot = snapshot
        expandIfSingleMonth()
    }

    /// The player the profile faced in this game.
    private func opponentName(of game: GameRecord) -> String {
        GameResults.opponentName(game, username: profile.username)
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
        GameResults.isWin(game, username: profile.username)
    }

    private func isDraw(_ game: GameRecord) -> Bool {
        GameResults.isDraw(game, username: profile.username)
    }

    private func isLoss(_ game: GameRecord) -> Bool {
        GameResults.isLoss(game, username: profile.username)
    }

    private func toggleResultFilter(_ filter: ResultFilter) {
        withAnimation(.default) {
            resultFilter = resultFilter == filter ? nil : filter
        }
    }

    /// Whether any non-search filter is active (drives the Clear button and
    /// the empty-state message).
    private var filtersActive: Bool {
        !searchQuery.isEmpty || resultFilter != nil || speedFilter != nil || dateFilter != nil
    }

    // MARK: Account tabs

    /// The account page's bottom tabs, in display order. Tapping the
    /// active tab again returns to the game list.
    private enum AccountTab: String, CaseIterable, Identifiable {
        case analyze = "Analyze All"
        case puzzles = "Puzzles"
        case repertoire = "Repertoire"
        case stats = "Stats"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .analyze: return "sparkles"
            case .puzzles: return "puzzlepiece"
            case .repertoire: return "list.bullet.rectangle"
            case .stats: return "chart.bar"
            }
        }
    }
    @State private var activeTab: AccountTab?

    var body: some View {
        Group {
            if let activeTab {
                switch activeTab {
                case .analyze: AnalyzeAllView(profile: profile)
                case .puzzles: PuzzlesView(profile: profile)
                case .repertoire: RepertoireView(profile: profile)
                case .stats: StatsView(profile: profile)
                }
            } else {
                gamesList
            }
        }
        .safeAreaInset(edge: .bottom) { accountTabBar }
        // On-demand game loading: the account's library is read the first
        // time its page opens. Every tab on this page feeds from
        // `model.games`, and the game list itself gates on areGamesLoaded.
        .task(id: profile.id) { await model.ensureGamesLoaded(for: profile) }
    }

    private var accountTabBar: some View {
        HStack(spacing: 0) {
            ForEach(AccountTab.allCases) { tab in
                Button {
                    withAnimation(.default) {
                        activeTab = activeTab == tab ? nil : tab
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.icon)
                            .font(.body)
                        Text(tab.rawValue)
                    }
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(activeTab == tab ? Theme.accent : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(activeTab == tab ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(.vertical, 8)
        .background(.regularMaterial)
    }

    private var gamesList: some View {
        List {
            if showResumeBanner, !isAnalyzingAll {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Analysis interrupted")
                                .font(.subheadline.weight(.semibold))
                            Text("Resume where it left off?")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Resume") {
                            showResumeBanner = false
                            model.analyzeAll(profile)
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Dismiss") {
                            AppModel.setAnalyzeAllPending(profile.id, pending: false)
                            showResumeBanner = false
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    // While the account's games load, say so — an account
                    // with thousands of games must not look like an empty one.
                    if model.areGamesLoaded(profile) {
                        statsLine
                    } else {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Loading games…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack(alignment: .firstTextBaseline) {
                        Button {
                            Task { await model.syncProfile(profile) }
                        } label: {
                            Label("Check for New Games", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(isBusy || !model.areGamesLoaded(profile))

                        if isDownloadRunning {
                            Button("Cancel Download", role: .destructive) {
                                model.cancelDownloadAll(profile)
                            }
                        }
                        if isAnalyzingAll {
                            Button("Cancel Analysis", role: .destructive) {
                                model.cancelAnalyzeAll(profile)
                            }
                        }
                        Spacer()
                        if model.areGamesLoaded(profile) {
                            Text("\(snapshot.filteredCount) games")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.subheadline)

                    // Speed and date-range filters, with a Clear when any
                    // non-search filter is active.
                    HStack(spacing: 10) {
                        Menu {
                            Button("All Speeds") { speedFilter = nil }
                            Divider()
                            ForEach(TimeControlCategory.allCases.filter { $0 != .unknown }) { category in
                                Button {
                                    speedFilter = speedFilter == category ? nil : category
                                } label: {
                                    if speedFilter == category {
                                        Label(category.label, systemImage: "checkmark")
                                    } else {
                                        Text(category.label)
                                    }
                                }
                            }
                        } label: {
                            Label(speedFilter?.label ?? "Speed", systemImage: "gauge.with.dots.needle.bottom.50percent")
                                .font(.caption)
                        }

                        Menu {
                            Button("All Time") { dateFilter = nil }
                            Divider()
                            ForEach(DateRangeFilter.allCases) { range in
                                Button {
                                    dateFilter = dateFilter == range ? nil : range
                                } label: {
                                    if dateFilter == range {
                                        Label(range.rawValue, systemImage: "checkmark")
                                    } else {
                                        Text(range.rawValue)
                                    }
                                }
                            }
                        } label: {
                            Label(dateFilter?.rawValue ?? "Date", systemImage: "calendar")
                                .font(.caption)
                        }

                        if speedFilter != nil || dateFilter != nil || resultFilter != nil {
                            Button("Clear") {
                                speedFilter = nil
                                dateFilter = nil
                                resultFilter = nil
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }

                    // Full-archive download progress under the Cancel button.
                    if case .downloading(let fraction, let downloaded) = model.syncStates[profile.id] {
                        VStack(alignment: .leading, spacing: 4) {
                            ProgressView(value: fraction)
                            Text("Downloading… \(downloaded) games · \(Int(fraction * 100))%")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    // Analyze-everything queue progress, same placement.
                    if case .analyzing(let done, let total) = model.syncStates[profile.id] {
                        VStack(alignment: .leading, spacing: 4) {
                            ProgressView(value: Double(done) / Double(max(total, 1)))
                            Text("Analyzing… \(done) of \(total) games")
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
                if snapshot.filteredCount == 0, filtersActive {
                    Text(searchQuery.isEmpty
                         ? "No games match the current filters."
                         : "No games match “\(searchQuery.trimmingCharacters(in: .whitespaces))”.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(snapshot.groups, id: \.header) { group in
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
        .toolbar {
            // The account's other screens live in the bottom tabs now;
            // only the exports remain in the menu.
            Menu {
                Button {
                    export(kind: .pgn)
                } label: {
                    Label("Export PGN", systemImage: "square.and.arrow.up")
                }
                Button {
                    export(kind: .csv)
                } label: {
                    Label("Export CSV", systemImage: "tablecells")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
        .sheet(isPresented: Binding(
            get: { exportFileURL != nil },
            set: { if !$0 { exportFileURL = nil } }
        )) {
            VStack(spacing: 16) {
                Text("Export ready")
                    .font(.headline)
                if let exportFileURL {
                    ShareLink(item: exportFileURL) {
                        Label("Share Export", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("Done") { exportFileURL = nil }
            }
            .padding()
            .presentationDetents([.height(220)])
        }
        .searchable(text: $searchQuery, placement: .navigationBarDrawer(displayMode: .automatic),
                    prompt: "Search by opponent name")
        // The snapshot fills in on appear and whenever its inputs change;
        // expandIfSingleMonth rides along inside refreshSnapshot. The resume
        // banner checks the interruption flag from the previous run.
        .onAppear {
            refreshSnapshot()
            showResumeBanner = AppModel.pendingAnalyzeAllProfiles().contains(profile.id)
        }
        .onChange(of: snapshotKey) { _ in refreshSnapshot() }
        .onChange(of: searchQuery) { _ in refreshSnapshot() }
        .onChange(of: resultFilter) { _ in refreshSnapshot() }
        .onChange(of: speedFilter) { _ in refreshSnapshot() }
        .onChange(of: dateFilter) { _ in refreshSnapshot() }
        .refreshable {
            await model.syncProfile(profile)
        }
    }

    /// Games bucketed by calendar month (newest month first), preserving the
    /// newest-first order within each bucket. Games without an end time
    /// collect under "Undated" at the bottom.
    private func bucketByMonth(_ games: [GameRecord]) -> [(header: String, games: [GameRecord])] {
        let calendar = Calendar.current
        var buckets: [Date: [GameRecord]] = [:]
        var undated: [GameRecord] = []
        for game in games {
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
        if expandedMonth == nil, snapshot.groups.count == 1 {
            expandedMonth = snapshot.groups[0].header
        }
    }

    private var isBusy: Bool {
        if case .syncing = model.syncStates[profile.id] { return true }
        return isDownloadRunning || isAnalyzingAll
    }

    private var isDownloadRunning: Bool {
        if case .downloading = model.syncStates[profile.id] { return true }
        return false
    }

    private var isAnalyzingAll: Bool {
        if case .analyzing = model.syncStates[profile.id] { return true }
        return false
    }

    @ViewBuilder
    private var statsLine: some View {
        HStack(spacing: 10) {
            // Tapping a pill filters the list to that result (tap again to
            // clear).
            // The profile's own W/D/L among the searched games: the counts
            // follow the search text but NOT the result filter (the pills
            // toggle that filter themselves and must stay switchable),
            // which refreshSnapshot mirrors in the snapshot.
            StatPill(text: "\(snapshot.wins)W", color: .green,
                     selected: resultFilter == .wins) { toggleResultFilter(.wins) }
            StatPill(text: "\(snapshot.draws)D", color: .secondary,
                     selected: resultFilter == .draws) { toggleResultFilter(.draws) }
            StatPill(text: "\(snapshot.losses)L", color: .red,
                     selected: resultFilter == .losses) { toggleResultFilter(.losses) }
            // Games whose result the app could not classify (in-progress or
            // exotic variant ends) keep W+D+L honest: they always sum to the
            // total with this bucket.
            if snapshot.other > 0 {
                StatPill(text: "\(snapshot.other)?", color: .secondary,
                         selected: resultFilter == .other) { toggleResultFilter(.other) }
            }
            Spacer()
        }
    }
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

struct GameRow: View {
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