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

            Section("Why Not Stockfish?") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("**License.** Stockfish is GPL-3; Hobbes is MIT, so this app can use it without copyleft obligations.")
                    Text("**Built to be embedded.** Hobbes is written in Rust and exposes a small UniFFI interface, so it links straight into this app as a static library.")
                    Text("**Native beats WebAssembly.** Stockfish is the stronger engine on paper, but a WebAssembly build gives up a great deal: constrained memory and threading, and no native code generation. Hobbes runs natively with NNUE evaluation across the device's performance cores — in practice, native Hobbes analyzes deeper per second than a sandboxed WASM Stockfish, so this app's analysis is the stronger of the two.")
                    Text("**Why you see WASM Stockfish everywhere anyway.** Most iOS chess apps run Stockfish compiled to WebAssembly for two practical reasons. First, cross-platform reuse: one WASM binary can serve the web and every mobile platform, so a project that started on the web gets app analysis almost for free. Second, license separation: Stockfish is GPL-3, and shipping it as a distinct module interpreted inside the app — rather than linked into the app's own compiled code — is a common way to keep the app's code under its own license while honoring Stockfish's. Neither reason applies to an app built natively around a permissively licensed engine, which is why this app takes the Hobbes route instead.")
                }
                .font(.subheadline)
                .padding(.vertical, 4)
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