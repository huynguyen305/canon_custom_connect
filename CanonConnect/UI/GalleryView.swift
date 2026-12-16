import SwiftUI
import ImageIO
import EOSCore

struct GalleryView: View {
    @EnvironmentObject var captures: CaptureCoordinator
    @EnvironmentObject var looks: LookStore

    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 4)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if captures.items.isEmpty {
                    Text("Ảnh chụp sẽ hiện ở đây ngay khi về tới điện thoại.")
                        .font(.footnote).foregroundStyle(.secondary).padding(.top, 40)
                }
                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(captures.items) { item in
                        NavigationLink(value: item) {
                            Thumbnail(url: item.url, kind: item.kind)
                        }
                    }
                }
                .padding(4)
            }
            .navigationTitle("Ảnh trên điện thoại")
            .navigationDestination(for: CapturedItem.self) { item in
                if item.kind == .raw {
                    RAWEditView(editor: RAWEditor(url: item.url, looks: looks))
                } else {
                    PhotoDetailView(item: item)
                }
            }
            .toolbar {
                Toggle("Lưu vào Ảnh", isOn: $captures.saveToPhotos).toggleStyle(.switch).font(.caption)
            }
        }
    }
}

struct Thumbnail: View {
    let url: URL
    let kind: CapturedFileKind
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Rectangle().fill(Color.white.opacity(0.06))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            }
            if kind == .raw {
                Text("RAW").font(.caption2.bold()).padding(3)
                    .background(Color.orange.opacity(0.85)).clipShape(RoundedRectangle(cornerRadius: 3)).padding(3)
            }
        }
        .frame(height: 100)
        .clipped()
        .task(id: url) { image = await Self.loadThumb(url) }
    }

    static func loadThumb(_ url: URL) async -> UIImage? {
        await Task.detached(priority: .utility) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 300,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
            return UIImage(cgImage: cg)
        }.value
    }
}

struct PhotoDetailView: View {
    let item: CapturedItem
    var body: some View {
        VStack {
            if let image = UIImage(contentsOfFile: item.url.path) {
                Image(uiImage: image).resizable().scaledToFit()
            }
            ShareLink(item: item.url) { Label("Chia sẻ", systemImage: "square.and.arrow.up") }
        }
        .navigationTitle(item.url.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
    }
}
