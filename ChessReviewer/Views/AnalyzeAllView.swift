import SwiftUI

/// The account's analyze-everything page: choose the speed, see how long
/// the run will take, watch its progress, and cancel it. Games are always
/// processed newest-first; games that already have a fresh analysis are
/// skipped, so the run can be stopped and restarted freely.
struct AnalyzeAllView: View {
    @EnvironmentObject private var model: AppModel
    let profile: PlayerProfile

    /// Bound to the global setting (the same choice the home screen makes):
    /// the queue analyzes at the speed shown here, and games with their own
    /// pinned speed keep theirs.
    @AppStorage("analysisSpeed") private var speedName: String = AnalysisSettings.defaultSpeedName

    @State private var estimate: (queued: Int, engineMs: Int, total: Int)? = nil

    private var isRunning: Bool {
        if case .analyzing = model.syncStates[profile.id] { return true }
        return false
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Analyzes every game without a stored analysis, newest first. Games with a fresh analysis are skipped, so it is safe to stop and restart.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }

            Section("Speed per Position") {
                Picker("Speed", selection: $speedName) {
                    ForEach(Array(AnalysisSettings.movetimeDefaults.keys).sorted(), id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .pickerStyle(.segmented)
                Text("A game with its own pinned speed (set in its review) keeps that speed.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Section("Estimate") {
                if let estimate {
                    HStack {
                        Text("Games to analyze")
                        Spacer()
                        Text("\(estimate.queued) of \(estimate.total)")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Approximate time")
                        Spacer()
                        Text(Self.formatDuration(estimate.engineMs))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                    }
                    Text("Engine time at the speeds above, with the app open. The phone pauses the run when it is locked or backgrounded; it resumes where it left off.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Counting games…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if case .analyzing(let done, let total) = model.syncStates[profile.id] {
                Section("Progress") {
                    ProgressView(value: Double(done) / Double(max(total, 1)))
                    Text("\(done) of \(total) games handled")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Cancel Analysis", role: .destructive) {
                        model.cancelAnalyzeAll(profile)
                    }
                }
            } else if model.queuedAnalyzeAllProfileIds.contains(profile.id) {
                Section("Progress") {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Queued")
                            .font(.subheadline.weight(.medium))
                    }
                    Text("Another account is analyzing right now — only one runs at a time. This one starts automatically when the engine is free.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Cancel from Queue", role: .destructive) {
                        model.cancelAnalyzeAll(profile)
                    }
                }
            } else {
                Section {
                    Button {
                        model.analyzeAll(profile)
                    } label: {
                        Label("Start Analyzing All Games", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    // Stale games (speed or engine change) re-run even when
                    // every game has a stored analysis, so only an empty
                    // account disables the button.
                    .disabled(!model.areGamesLoaded(profile) || (estimate?.total ?? 1) == 0)
                }
            }
        }
        .navigationTitle("Analyze All")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // The page pre-selects Quick when no speed has ever been chosen;
            // an explicit pick (here or on the home screen) is kept, since the
            // picker is bound to the shared setting.
            if UserDefaults.standard.object(forKey: "analysisSpeed") == nil {
                speedName = "Quick (100 ms)"
            }
        }
        .task(id: estimateTaskKey) { await refreshEstimate() }
    }

    /// Re-count whenever the game list's shape or the speed changes (the
    /// estimate's per-game speeds depend on both).
    private var estimateTaskKey: String {
        let games = model.games[profile.id] ?? []
        return "\(games.count)|\(games.first?.id ?? "-")|\(speedName)"
    }

    private func refreshEstimate() async {
        estimate = await model.analyzeAllEstimate(profile)
    }

    static func formatDuration(_ ms: Int) -> String {
        let seconds = ms / 1000
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3600
        let minutes = (seconds % 3600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        if minutes > 0 { return "\(minutes)m" }
        return "\(seconds)s"
    }
}
