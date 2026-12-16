import SwiftUI

/// Photos already on the memory card (USB only): thumbnails and download to the phone.
struct CardView: View {
    @EnvironmentObject var card: CardBrowser
    @EnvironmentObject var captures: CaptureCoordinator

    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 4)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if card.entries.isEmpty {
                    Text("Cắm cáp USB-C vào máy ảnh để xem ảnh trên thẻ.")
                        .font(.footnote).foregroundStyle(.secondary).padding(.top, 40)
                }
                if let message = card.message {
                    Text(message).font(.caption).foregroundStyle(.orange).padding(.horizontal)
                }
                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(card.entries) { entry in
                        Button {
                            card.download(entry) { url in captures.importDownloaded(url: url) }
                        } label: {
                            ZStack(alignment: .bottom) {
                                Rectangle().fill(Color.white.opacity(0.06))
                                if let thumb = card.thumbnails[entry.id] {
                                    Image(uiImage: thumb).resizable().scaledToFill()
                                }
                                HStack {
                                    Text(entry.name).font(.caption2).lineLimit(1)
                                    Spacer()
                                    if card.downloading.contains(entry.id) {
                                        ProgressView().scaleEffect(0.6)
                                    } else {
                                        Image(systemName: "arrow.down.circle")
                                    }
                                }
                                .padding(3)
                                .background(.black.opacity(0.55))
                            }
                            .frame(height: 100)
                            .clipped()
                        }
                        .buttonStyle(.plain)
                        .onAppear { card.loadThumbnail(entry) }
                    }
                }
                .padding(4)
            }
            .navigationTitle("Ảnh trên thẻ")
            .toolbar {
                Button { card.refresh() } label: { Image(systemName: "arrow.clockwise") }
            }
        }
    }
}
