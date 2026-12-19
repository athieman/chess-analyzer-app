import SwiftUI

/// Credits for the chess engine this app is built on, with a link to the
/// upstream repository and the engine's license text.
struct AboutView: View {
    private let engineVersion: String

    init() {
        engineVersion = ChessEngine().version()
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Hobbes Chess Engine")
                        .font(.title3.bold())
                    Text("Analysis, replay, and move evaluation in this app are powered by Hobbes, a strong open-source chess engine written in Rust with NNUE evaluation.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("Engine version \(engineVersion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)

                Link(destination: URL(string: "https://github.com/kelseyde/hobbes-chess-engine")!) {
                    Label("github.com/kelseyde/hobbes-chess-engine", systemImage: "link")
                }
            }

            Section("License") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Hobbes is distributed under the MIT license, reproduced in full below.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(licenseText)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }
                .padding(.vertical, 4)
            }

            Section("Why Not Stockfish?") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("**License.** Stockfish is GPL-3; Hobbes is MIT, so this app can use it without copyleft obligations.")
                    Text("**Built to be embedded.** Hobbes is written in Rust and exposes a small UniFFI interface, so it links straight into this app as a static library — and into the planned Android app the same way.")
                    Text("**Strong enough.** Hobbes is a top-20 hobbyist engine with NNUE evaluation — plenty for post-game analysis of human games.")
                    Text("And the name was irresistible: it comes from Calvin and Hobbes.")
                }
                .font(.subheadline)
                .padding(.vertical, 4)
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var licenseText: String {
        guard let url = Bundle.main.url(forResource: "HobbesEngine-LICENSE", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "License text unavailable."
        }
        return text
    }
}