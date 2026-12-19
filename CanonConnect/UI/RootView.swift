import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: AppModel
    /// Changing the language rebuilds the tabs so every label is drawn again in the new language.
    @AppStorage(L10n.storageKey) private var language = AppLanguage.en.rawValue

    var body: some View {
        TabView(selection: $model.selectedTab) {
            CaptureView()
                .tabItem { Label(tr("Chụp"), systemImage: "camera.aperture") }
                .tag(AppTab.capture)
            GalleryView()
                .tabItem { Label(tr("Ảnh"), systemImage: "photo.on.rectangle") }
                .tag(AppTab.gallery)
            CardView()
                .tabItem { Label(tr("Thẻ nhớ"), systemImage: "sdcard") }
                .tag(AppTab.card)
            StylesView()
                .tabItem { Label("Style", systemImage: "camera.filters") }
                .tag(AppTab.styles)
            SettingsView()
                .tabItem { Label(tr("Cài đặt"), systemImage: "gearshape") }
                .tag(AppTab.connect)
        }
        .id(language)
        .environment(\.locale, L10n.locale)
    }
}
