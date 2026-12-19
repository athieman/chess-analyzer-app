import SwiftUI

/// Explains the classification badges drawn on the review board, chess.com
/// style. Opened from the info button in the review status bar.
struct ClassificationLegendView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Badges on the board mark how each move was judged against the engine's best move. The badge appears on the square a move landed on.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                ForEach(MoveClassification.all, id: \.self) { classification in
                    HStack(alignment: .top, spacing: 12) {
                        badgePreview(classification)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(classification.label)
                                .font(.subheadline.weight(.semibold))
                            Text(description(for: classification))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .navigationTitle("Move badges")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    /// The board badge itself: a tinted capsule with the glyph, as drawn in
    /// the top-right corner of the moved piece's square.
    private func badgePreview(_ classification: MoveClassification) -> some View {
        Group {
            if let glyph = classification.boardMarkGlyph {
                Text(glyph)
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(classification.tint, in: Capsule())
            } else {
                Text("—")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.15), in: Capsule())
            }
        }
        .frame(width: 52, alignment: .center)
    }

    private func description(for classification: MoveClassification) -> String {
        switch classification {
        case .brilliant:
            return "A sound sacrifice: the engine's best move, giving up material while keeping the position solid."
        case .best:
            return "The engine's top choice for the position."
        case .excellent:
            return "Within 30 centipawns of the engine's best."
        case .good:
            return "No badge — a solid move within 70 centipawns of best."
        case .inaccuracy:
            return "A small error: up to 150 centipawns worse than best."
        case .mistake:
            return "A significant error: up to 300 centipawns worse than best."
        case .blunder:
            return "A severe error: more than 300 centipawns worse than best, or throwing away a winning position."
        }
    }
}