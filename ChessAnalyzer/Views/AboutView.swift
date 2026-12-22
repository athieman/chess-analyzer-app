import SwiftUI

/// Credits for the software this app is built on: Stockfish, the analysis
/// engine library, and this app itself — each with its repository link —
/// followed by the license text.
struct AboutView: View {
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Stockfish 19")
                        .font(.title3.bold())
                    Text("Move evaluation in this app is powered by Stockfish, the strongest open-source chess engine. Its NNUE evaluation runs natively on the device — including the faster dot-product instructions on supported hardware.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)

                Link(destination: URL(string: "https://github.com/official-stockfish/Stockfish")!) {
                    Label("github.com/official-stockfish/Stockfish", systemImage: "link")
                }
            }

            Section("Chess Analysis Engine") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("The Rust analysis library powering this app: move classification, plain-language explanations, and the Stockfish shim.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Link(destination: URL(string: "https://github.com/athieman/chess-analyzer-engine")!) {
                        Label("github.com/athieman/chess-analyzer-engine", systemImage: "link")
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Chess Analyzer") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("This app — open source under the GPL.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Link(destination: URL(string: "https://github.com/athieman/chess-analyzer-app")!) {
                        Label("github.com/athieman/chess-analyzer-app", systemImage: "link")
                    }
                }
                .padding(.vertical, 4)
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