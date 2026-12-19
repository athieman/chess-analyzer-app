import SwiftUI

/// Post-game accuracy summary: per-side accuracy, classification counts, and
/// the worst moves.
struct AccuracyView: View {
    @EnvironmentObject private var model: AppModel
    let game: GameRecord
    let profile: PlayerProfile
    let analysis: GameAnalysis

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Accuracy") {
                    HStack(spacing: 16) {
                        accuracyCard(color: "w", name: game.white)
                        accuracyCard(color: "b", name: game.black)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    Text("Analysis: \(analysis.engineInfo) · \(Date(timeIntervalSince1970: Double(analysis.analyzedAtMs) / 1000).formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Move quality") {
                    ForEach(MoveClassification.all.reversed(), id: \.self) { classification in
                        HStack {
                            ClassificationChip(classification: classification)
                            Spacer()
                            Text("\(analysis.countsWhite[classification.key] ?? 0)")
                                .font(.subheadline.monospacedDigit())
                                .frame(minWidth: 28, alignment: .trailing)
                            Text("–")
                                .foregroundStyle(.secondary)
                            Text("\(analysis.countsBlack[classification.key] ?? 0)")
                                .font(.subheadline.monospacedDigit())
                                .frame(minWidth: 28)
                        }
                    }
                }

                Section("Worst moments") {
                    let worst = analysis.plies
                        .filter { $0.cpLoss >= 150 }
                        .sorted { $0.cpLoss > $1.cpLoss }
                        .prefix(5)
                    if worst.isEmpty {
                        Text("No major mistakes — a clean game!")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(worst.enumerated()), id: \.offset) { _, assessment in
                        HStack {
                            Text(plyLabel(Int(assessment.ply)))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(assessment.san)
                                .font(.subheadline.weight(.semibold))
                            ClassificationChip(classification: assessment.classification)
                            Spacer()
                            Text("−\(Int(assessment.cpLoss)) cp")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Game summary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func accuracyCard(color: String, name: String) -> some View {
        VStack(spacing: 6) {
            Text(Formatting.accuracyText(color == "w" ? analysis.accuracyWhite : analysis.accuracyBlack))
                .font(.title.bold().monospacedDigit())
            Text(name)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(
            (color == "w" ? Color.gray.opacity(0.12) : Color.black.opacity(0.08)),
            in: RoundedRectangle(cornerRadius: 12)
        )
    }

    private func plyLabel(_ ply: Int) -> String {
        let moveNumber = (ply + 1) / 2
        return ply % 2 == 1 ? "\(moveNumber)." : "\(moveNumber)…"
    }
}