import SwiftUI

/// Credits for the chess engine this app is built on, with a link to the
/// upstream repository and the license text.
struct AboutView: View {
    private let engineVersion: String

    init() {
        engineVersion = ChessEngine().version()
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Stockfish 19")
                        .font(.title3.bold())
                    Text("Analysis, replay, and move evaluation in this app are powered by Stockfish, the strongest open-source chess engine. Its NNUE evaluation runs natively on the device — including the faster dot-product instructions on supported hardware.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("Engine version \(engineVersion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)

                Link(destination: URL(string: "https://github.com/official-stockfish/Stockfish")!) {
                    Label("github.com/official-stockfish/Stockfish", systemImage: "link")
                }
            }

            Section("License") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("This app and the Stockfish engine it includes are distributed under the GNU General Public License, version 3, reproduced in full below.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(licenseText)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var licenseText: String {
        guard let url = Bundle.main.url(forResource: "EngineLicense-GPL-3.0", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "License text unavailable."
        }
        return text
    }
}