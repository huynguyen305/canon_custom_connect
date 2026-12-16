import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        TabView {
            CaptureView()
                .tabItem { Label("Chụp", systemImage: "camera.aperture") }
            GalleryView()
                .tabItem { Label("Ảnh", systemImage: "photo.on.rectangle") }
            CardView()
                .tabItem { Label("Thẻ nhớ", systemImage: "sdcard") }
            StylesView()
                .tabItem { Label("Style", systemImage: "camera.filters") }
            ConnectView()
                .tabItem { Label("Kết nối", systemImage: "cable.connector") }
        }
    }
}
