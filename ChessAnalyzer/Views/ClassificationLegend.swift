import SwiftUI

/// Compact inline legend for the classification badges drawn on the review
/// board: each badge's glyph capsule and label, nothing else. Sits between
/// the last-move banner and the move strip.
struct MoveBadgeLegend: View {
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(MoveClassification.all, id: \.self) { classification in
                    HStack(spacing: 5) {
                        badge(classification)
                        Text(classification.label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    /// The board badge itself, miniaturised: "good" moves show a dash
    /// because they deliberately carry no badge.
    private func badge(_ classification: MoveClassification) -> some View {
        Group {
            if let glyph = classification.boardMarkGlyph {
                Text(glyph)
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(classification.tint, in: Capsule())
            } else {
                Text("—")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.15), in: Capsule())
            }
        }
    }
}