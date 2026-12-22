import SwiftUI

@main
struct ChessAnalyzerApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Footprint logging + memory-warning response (jetsam kills leave
        // no crash report; the device console is the only observation channel).
        MemoryMonitor.start()
    }

    /// UI tests launch with SKIP_NETWORK_SYNC=1 so the app never touches
    /// the chess.com/Lichess APIs: the seeded test account is not a real
    /// one, and a live sync would pull whatever the platform returns for it.
    static let skipNetworkSync =
        ProcessInfo.processInfo.environment["SKIP_NETWORK_SYNC"] == "1"

    var body: some Scene {
        WindowGroup {
            // The app is dark-themed: every iOS control (lists, pickers,
            // toggles, sheets, bars) renders dark regardless of the device
            // appearance, with the brand green as the tint.
            //
            // Until the launch decode of saved accounts' game files is
            // done, show the loading screen instead of the account list —
            // otherwise opening an account lands on an empty game list
            // that fills in seconds later.
            Group {
                if model.startupComplete {
                    ProfileListView()
                } else {
                    StartupLoadingView()
                }
            }
            .environmentObject(model)
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
            .task { await model.load() }
            .onChange(of: scenePhase) { phase in
                if phase == .active, !Self.skipNetworkSync {
                    Task { await model.syncOnForeground() }
                }
            }
        }
    }
}