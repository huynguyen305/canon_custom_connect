import SwiftUI

/// Photos already on the memory card (USB only), grouped by shooting day like the Photos app.
/// Tap "Chọn" to pick photos one by one or a whole day, then import them in one go.
struct CardView: View {
    @EnvironmentObject var card: CardBrowser
    @EnvironmentObject var captures: CaptureCoordinator
    @State private var selecting = false

    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 2)]

    var body: some View {
        NavigationStack {
            ScrollView {
                Picker("Loại", selection: $card.filter) {
                    ForEach(CardBrowser.Filter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                if card.entries.isEmpty {
                    Text("Cắm cáp USB-C vào máy ảnh để xem ảnh trên thẻ.")
                        .font(.footnote).foregroundStyle(.secondary).padding(.top, 40)
                }
                if let message = card.message {
                    Text(message).font(.caption).foregroundStyle(.secondary).padding(.horizontal)
                }

                LazyVStack(alignment: .leading, spacing: 12, pinnedViews: [.sectionHeaders]) {
                    ForEach(card.days) { day in
                        Section {
                            LazyVGrid(columns: columns, spacing: 2) {
                                ForEach(day.entries) { entry in cell(entry) }
                            }
                        } header: {
                            header(day)
                        }
                    }
                }
                .padding(.bottom, 80)
            }
            .navigationTitle("Ảnh trên thẻ")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { card.refresh() } label: { Image(systemName: "arrow.clockwise") }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(selecting ? "Xong" : "Chọn") {
                        selecting.toggle()
                        if !selecting { card.selected = [] }
                    }
                    .disabled(card.entries.isEmpty)
                }
            }
            .safeAreaInset(edge: .bottom) { importBar }
        }
    }

    private func header(_ day: CardBrowser.Day) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(day.date.map { Self.dayFormatter.string(from: $0) } ?? "Không rõ ngày")
                    .font(.headline)
                Text("\(day.entries.count) tệp").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if selecting {
                Button(card.isWholeDaySelected(day) ? "Bỏ chọn" : "Chọn cả ngày") { card.toggleDay(day) }
                    .font(.subheadline)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func cell(_ entry: CardBrowser.Entry) -> some View {
        let isSelected = card.selected.contains(entry.id)
        return Button {
            if selecting {
                card.toggle(entry)
            } else {
                card.download(entry) { url in await captures.importDownloaded(url: url) }
            }
        } label: {
            ZStack {
                Rectangle().fill(Color.white.opacity(0.06))
                if let thumb = card.thumbnails[entry.id] {
                    Image(uiImage: thumb).resizable().scaledToFill()
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity)
            .frame(height: 96)
            .clipped()
            .overlay(alignment: .bottomLeading) {
                Text(entry.kind == .raw ? "RAW" : entry.kind == .video ? "VIDEO" : "")
                    .font(.system(size: 9, weight: .bold))
                    .padding(2)
                    .background(entry.kind == .jpeg ? Color.clear : Color.black.opacity(0.6))
                    .padding(3)
            }
            .overlay(alignment: .bottomTrailing) {
                Group {
                    if card.downloading.contains(entry.id) {
                        ProgressView().scaleEffect(0.6)
                    } else if selecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected ? Color.accentColor : Color.white)
                            .background(Circle().fill(isSelected ? Color.white : Color.black.opacity(0.3)))
                    } else if card.imported.contains(entry.name) {
                        Image(systemName: "checkmark.circle").foregroundStyle(.green)
                    }
                }
                .padding(4)
            }
            .overlay(isSelected ? Color.white.opacity(0.25) : Color.clear)
        }
        .buttonStyle(.plain)
        .onAppear { card.loadThumbnail(entry) }
    }

    @ViewBuilder
    private var importBar: some View {
        if let p = card.progress {
            HStack {
                ProgressView(value: Double(p.done), total: Double(max(p.total, 1)))
                Text("\(p.done)/\(p.total)").font(.caption.monospacedDigit())
                Button("Dừng") { card.cancelImport() }.font(.caption)
            }
            .padding()
            .background(.bar)
        } else if selecting {
            HStack {
                Text("Đã chọn \(card.selected.count)").font(.subheadline)
                Spacer()
                Button {
                    card.importSelected { url in await captures.importDownloaded(url: url) }
                } label: {
                    Label("Nhập", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .disabled(card.selected.isEmpty)
            }
            .padding()
            .background(.bar)
        }
    }

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "vi_VN")
        f.dateFormat = "EEEE, d MMMM yyyy"
        return f
    }()
}
