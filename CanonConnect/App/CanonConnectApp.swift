import SwiftUI

@main
struct CanonConnectApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.looks)
                .environmentObject(model.captures)
                .environmentObject(model.card)
                .preferredColorScheme(.dark)
        }
    }
}
