import SwiftUI

/// The screen a game opens to: both players with their accuracies and the
/// move-classification counts, plus the entry point into the review. The
/// analysis runs (or resumes) while this screen is shown; "Start Review"
/// unlocks when it completes.
struct GameSummaryView: View {
    @EnvironmentObject private var model: AppModel
    let game: GameRecord
    let profile: PlayerProfile

    @State private var analysis: GameAnalysis?

    /// The analysis to display: only when it matches the current speed
    /// setting; stale results trigger a re-run instead of being shown.
    private var currentAnalysis: GameAnalysis? {
        guard let analysis, !analysis.isStaleForCurrentSpeed else { return nil }
        return analysis
    }

    var body: some View {
        List {
            Section {
                playerRow(color: "w")
                playerRow(color: "b")
            }

            if let analysis = currentAnalysis {
                Section("Move quality") {
                    // Best classification first, worst last; empty rows hidden.
                    ForEach(MoveClassification.all, id: \.self) { classification in
                        let white = analysis.countsWhite[classification.key] ?? 0
                        let black = analysis.countsBlack[classification.key] ?? 0
                        if white > 0 || black > 0 {
                            HStack {
                                ClassificationChip(classification: classification)
                                Spacer()
                                Text("\(white)")
                                    .font(.subheadline.monospacedDigit())
                                    .frame(minWidth: 28, alignment: .trailing)
                                Text("–").foregroundStyle(.secondary)
                                Text("\(black)")
                                    .font(.subheadline.monospacedDigit())
                                    .frame(minWidth: 28)
                            }
                        }
                    }
                }
            } else {
                Section {
                    statusRow
                }
            }

            if currentAnalysis != nil {
                Section {
                    NavigationLink {
                        GameReviewView(game: game, profile: profile)
                    } label: {
                        Text("Start Review")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .navigationTitle("Game summary")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadOrStart() }
        .onReceive(NotificationCenter.default.publisher(for: .analysisDidComplete)) { note in
            if let key = note.object as? String, key == AppModel.analysisKey(game) {
                // Reload from the store and re-check staleness (a re-run may
                // itself be stale if the speed changed mid-analysis).
                Task {
                    analysis = await model.fetchAnalysis(game, profile: profile)
                    await loadOrStart()
                }
            }
        }
    }

    private func playerRow(color: String) -> some View {
        HStack {
            Text(color == "w" ? game.white : game.black)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            if game.color(of: profile.username) == color {
                Text("You")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Theme.accent.opacity(0.2), in: Capsule())
                    .foregroundStyle(Theme.accent)
            }
            Spacer()
            Text(Formatting.accuracyText(color == "w" ? currentAnalysis?.accuracyWhite : currentAnalysis?.accuracyBlack))
                .font(.title3.bold().monospacedDigit())
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var statusRow: some View {
        switch model.analysisState(for: game) {
        case .running(let fraction):
            HStack(spacing: 8) {
                ProgressView(value: fraction)
                Text("Analyzing \(Int(fraction * 100))%")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .failed(let message):
            Button("Analysis failed — retry") { model.analyze(game, profile: profile) }
                .foregroundStyle(.red)
        default:
            Button("Analyze") { model.analyze(game, profile: profile) }
                .font(.subheadline.bold())
        }
    }

    private func loadOrStart() async {
        if analysis == nil {
            analysis = await model.fetchAnalysis(game, profile: profile)
        }
        let state = model.analysisState(for: game)
        if case .running = state { return } // progress is already showing
        if analysis == nil {
            if case .none = state { model.analyze(game, profile: profile) }
        } else if analysis!.isStaleForCurrentSpeed, !isFailed(state) {
            // The speed setting changed since this analysis ran (or a
            // re-run finished at an older speed): redo it.
            model.analyze(game, profile: profile, force: true)
        }
    }

    private func isFailed(_ state: AnalysisState) -> Bool {
        if case .failed = state { return true }
        return false
    }
}