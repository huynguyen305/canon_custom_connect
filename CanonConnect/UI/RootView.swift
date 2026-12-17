import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        TabView(selection: $model.selectedTab) {
            CaptureView()
                .tabItem { Label("Chụp", systemImage: "camera.aperture") }
                .tag(AppTab.capture)
            GalleryView()
                .tabItem { Label("Ảnh", systemImage: "photo.on.rectangle") }
                .tag(AppTab.gallery)
            CardView()
                .tabItem { Label("Thẻ nhớ", systemImage: "sdcard") }
                .tag(AppTab.card)
            StylesView()
                .tabItem { Label("Style", systemImage: "camera.filters") }
                .tag(AppTab.styles)
            ConnectView()
                .tabItem { Label("Kết nối", systemImage: "cable.connector") }
                .tag(AppTab.connect)
        }
    }
}
