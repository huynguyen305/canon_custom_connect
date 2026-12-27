import SwiftUI

/// Three tabs: Shoot, Library, Styles. Settings opens full screen over them.
struct RootView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var theme = Theme.shared
    /// Changing the language rebuilds the tabs so every label is drawn again in the new language.
    @AppStorage(L10n.storageKey) private var language = AppLanguage.en.rawValue

    var body: some View {
        TabView(selection: $model.selectedTab) {
            CaptureView()
                .tabItem { Label(tr("Chụp"), systemImage: "camera") }
                .tag(AppTab.capture)
            LibraryView()
                .tabItem { Label(tr("Thư viện"), systemImage: "photo.on.rectangle") }
                .tag(AppTab.library)
            StylesView()
                .tabItem { Label("Style", systemImage: "camera.filters") }
                .tag(AppTab.styles)
        }
        .id(language)
        .tint(theme.accent)
        .toolbarBackground(Palette.ground, for: .tabBar)
        .environment(\.locale, L10n.locale)
        .fullScreenCover(item: $model.settings) { page in
            SettingsView(start: page)
                .environmentObject(model)
                .environmentObject(model.looks)
                .environmentObject(model.captures)
                .environment(\.locale, L10n.locale)
        }
    }
}
