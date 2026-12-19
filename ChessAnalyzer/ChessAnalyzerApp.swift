import SwiftUI

@main
struct ChessAnalyzerApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ProfileListView()
                .environmentObject(model)
                .task { await model.load() }
                .onChange(of: scenePhase) { phase in
                    if phase == .active {
                        Task { await model.syncOnForeground() }
                    }
                }
        }
    }
}