import SwiftUI

@main
struct CanonConnectApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.looks)
                .environmentObject(model.captures)
                .environmentObject(model.card)
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase) { phase in model.scenePhaseChanged(background: phase == .background) }
        }
    }
}
