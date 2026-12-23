import SwiftUI

/// The "1." / "1…" move-number label for a ply: odd plies are White's move
/// (label the pair), even plies Black's (label the pair about to start).
func plyLabel(_ ply: Int) -> String {
    let moveNumber = (ply + 1) / 2
    return ply % 2 == 1 ? "\(moveNumber)." : "\(moveNumber)…"
}

/// Two rows: the game's main line on top, and — when the user has played
/// moves that were not actually played — the explored line below it. Tapping
/// a chip navigates; the current node is highlighted.
struct GameReviewMoveStrip: View {
    let moves: [(uci: String, san: String)]
    @Binding var ply: Int
    @Binding var linePly: Int?
    let exploration: [ExplorationStep]
    let explorationRoot: Int?
    /// The stored/live analysis lookup for a game ply (classification dots).
    let assessmentAt: (Int) -> MoveAssessment?
    let jump: (Int) -> Void
    let jumpToLine: (Int) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 2) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        moveChip(ply: 0, label: "1", san: nil)
                        ForEach(Array(moves.enumerated()), id: \.offset) { index, move in
                            moveChip(
                                ply: index + 1,
                                label: plyLabel(index + 1),
                                san: move.san
                            )
                        }
                    }
                    .padding(.vertical, 4)
                }

                if let root = explorationRoot, !exploration.isEmpty {
                    // The explored line, one row below the game tree.
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            // Branch marker: tapping returns to the game
                            // position the explored line diverges from.
                            Button {
                                jump(root)
                            } label: {
                                Text("↪ \(plyLabel(root))")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                            ForEach(Array(exploration.enumerated()), id: \.element.id) { index, step in
                                lineChip(index: index + 1, step: step, root: root)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .onChange(of: ply) { newValue in
                withAnimation(.default) { proxy.scrollTo(newValue, anchor: .center) }
            }
            .onChange(of: linePly) { newValue in
                withAnimation(.default) {
                    if let newValue { proxy.scrollTo("line\(newValue)", anchor: .center) }
                }
            }
        }
    }

    private func moveChip(ply: Int, label: String, san: String?) -> some View {
        let assessment = san == nil ? nil : assessmentAt(ply)
        let isCurrent = linePly == nil && ply == self.ply
        return Button {
            jump(ply)
        } label: {
            chipLabel(label: label, san: san ?? "·", dotColor: assessment?.classification?.tint, isCurrent: isCurrent)
        }
        .buttonStyle(.plain)
        .id(ply)
    }

    /// A chip on the explored-line row; classification dots come from the
    /// explored move's own classification.
    private func lineChip(index: Int, step: ExplorationStep, root: Int) -> some View {
        Button {
            jumpToLine(index)
        } label: {
            chipLabel(label: plyLabel(root + index), san: step.san, dotColor: step.classification?.tint, isCurrent: linePly == index)
        }
        .buttonStyle(.plain)
        .id("line\(index)")
    }

    private func chipLabel(label: String, san: String, dotColor: Color?, isCurrent: Bool) -> some View {
        VStack(spacing: 2) {
            Text(label).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            Text(san).font(.caption.weight(.semibold))
            Circle()
                .fill(dotColor ?? Color.clear)
                .frame(width: 6, height: 6)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(isCurrent ? Color.accentColor.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
    }
}