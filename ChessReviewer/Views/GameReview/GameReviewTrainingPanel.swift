import SwiftUI

/// The "find the better move" panel shown under the board during a training
/// pause: the question while the user is thinking, then the verdict and the
/// explanation of the best move after a guess.
struct TrainingPanelView: View {
    let session: TrainingSession
    /// Drives the success flourish animation.
    let celebrate: Bool
    /// The paused ply's assessment (SAN, best move, explanation).
    let assessment: MoveAssessment?
    /// Precomputed question text — it depends on the game and player
    /// context, which live on the review screen.
    let questionText: String
    let onSkip: () -> Void
    let onContinue: () -> Void

    var body: some View {
        // Precompute the display strings: interpolated optional-chained
        // expressions inside the view builder exceed the type checker's
        // patience otherwise.
        let bestDisplay = assessment.flatMap(\.bestSan)
        let playedDisplay = assessment.flatMap(\.san)
        VStack(alignment: .leading, spacing: 10) {
            switch session.phase {
            case .asking:
                Label("Try to find a better move.", systemImage: "figure.wave")
                    .font(.headline)
                Text(questionText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

            case .result(let userMove, let correct):
                if correct {
                    HStack(spacing: 8) {
                        Text(celebrate ? "🎉" : "🎯")
                            .font(.largeTitle)
                            .scaleEffect(celebrate ? 1.15 : 1.0)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Great find — \(bestDisplay ?? userMove) is best!")
                                .font(.headline)
                            Text("You spotted the improvement over \(playedDisplay ?? "?").")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .animation(.spring(duration: 0.45), value: celebrate)
                } else {
                    Label("Not quite", systemImage: "xmark.octagon")
                        .font(.headline)
                        .foregroundStyle(.orange)
                    Text("You played \(userMove); the best move was \(bestDisplay ?? "?").")
                        .font(.subheadline)
                }
                if let explanation = assessment?.explanation ?? fallbackExplanation() {
                    Text(explanation)
                        .font(.subheadline)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                }

            }

            HStack {
                if case .asking = session.phase {
                    Button("Skip") { onSkip() }
                        .font(.subheadline)
                } else {
                    Spacer()
                    Button {
                        onContinue()
                    } label: {
                        Text("Continue").bold()
                    }
                    .buttonStyle(.borderedProminent)
                    .font(.subheadline)
                }
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.25), lineWidth: 1))
    }

    /// Generic explanation when the engine didn't precompute one.
    private func fallbackExplanation() -> String? {
        guard let bestSan = assessment?.bestSan else { return nil }
        return "The engine's top choice here is \(bestSan)."
    }
}