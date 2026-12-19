import SwiftUI

@main
struct ChessAnalyzerApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            // The app is dark-themed: every iOS control (lists, pickers,
            // toggles, sheets, bars) renders dark regardless of the device
            // appearance, with the brand green as the tint.
            ProfileListView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .task { await model.load() }
                .onChange(of: scenePhase) { phase in
                    if phase == .active {
                        Task { await model.syncOnForeground() }
                    }
                }
        }
    }
}