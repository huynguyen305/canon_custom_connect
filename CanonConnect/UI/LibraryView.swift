import SwiftUI
import EOSCore

/// One library for the photos on this phone and on the camera's card: same grid by day, same
/// selecting, same viewer. The card side counts what isn't on the phone yet and imports it with
/// one button.
struct LibraryView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var captures: CaptureCoordinator
    @EnvironmentObject var card: CardBrowser
    @EnvironmentObject var looks: LookStore
    @ObservedObject private var theme = Theme.shared

    private enum Source { case phone, card }
    private enum Filter: Hashable { case all, new, jpeg, raw, styled, video }

    @State private var source: Source = .phone
    @State private var filter: Filter = .all
    @State private var selecting = false
    @State private var selected: Set<String> = []
    /// Days folded away. Only the newest day starts open on the card, so older thumbnails load
    /// when their day is opened.
    @State private var folded: Set<String> = []
    @State private var seededCard = false

    @State private var viewing: CapturedItem?
    @State private var viewingCard: CardBrowser.Entry?
    @State private var editing: EditBatch?
    @State private var comparing: CompareBatch?
    @State private var cleaning = false
    @State private var importing: ImportRequest?
    @State private var shareURLs: [URL] = []
    @State private var sharing = false
    @State private var busy = false
    @State private var deleteRequest: Set<String>?
    @State private var cardDelete: Set<String>?
    @State private var askKind = false
    @State private var note: String?

    @AppStorage(GridDensity.key) private var gridColumns = 3
    @State private var pinchStart: Int?

    struct ImportRequest: Identifiable {
        let id = UUID()
        let ids: Set<String>
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            sourceSwitch
            filterRow
            if source == .card { cardBanner }
            grid
        }
        .foregroundStyle(Palette.text)
        .background(Palette.ground.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) { if selecting { actionBar } }
        .overlay { if busy { ProgressView().padding(20).background(Palette.panel, in: RoundedRectangle(cornerRadius: 12)) } }
        .notice(note)
        .onAppear {
            captures.reloadFromDisk()
            if source == .card { model.prepareCard() }
        }
        .onChange(of: model.session?.transport.displayName) { _ in if source == .card { model.prepareCard() } }
        .onChange(of: cardDays.first?.id) { _ in seedCard() }
        .onChange(of: captures.lastMessage) { m in if let m { say(m) } }
        .fullScreenCover(item: $viewing, onDismiss: { if !captures.bin.isEmpty { deleteRequest = [] } }) { item in
            PhoneViewer(items: phoneDays.flatMap(\.items), startID: item.id)
                .environmentObject(captures).environmentObject(looks)
        }
        .fullScreenCover(item: $viewingCard, onDismiss: { if !card.bin.isEmpty { cardDelete = card.bin } }) { entry in
            CardPhotoViewer(entries: cardDays.flatMap(\.items), startID: entry.id)
                .environmentObject(card).environmentObject(captures)
        }
        .fullScreenCover(item: $editing, onDismiss: endSelecting) { b in
            PhotoEditView(items: b.items).environmentObject(captures).environmentObject(looks)
        }
        .fullScreenCover(item: $comparing, onDismiss: finishTool) { b in
            CompareView(items: b.items).environmentObject(captures)
        }
        .fullScreenCover(isPresented: $cleaning, onDismiss: finishTool) {
            SimilarGroupsView(items: captures.items).environmentObject(captures)
        }
        .sheet(item: $importing) { r in
            ImportSheet(ids: r.ids) { endSelecting() }
                .environmentObject(card).environmentObject(captures)
        }
        .sheet(isPresented: $sharing) { ShareSheet(items: shareURLs) }
        .deleteOnce($deleteRequest, captures: captures) { ok in if ok { endSelecting() } }
        .alert(tr("Xoá %@ tệp khỏi thẻ nhớ?", "\(cardDelete?.count ?? 0)"),
               isPresented: Binding(get: { cardDelete != nil }, set: { if !$0 { cardDelete = nil } }),
               presenting: cardDelete) { ids in
            Button(tr("Xoá khỏi thẻ"), role: .destructive) {
                Task {
                    _ = await card.delete(ids)
                    card.bin = []
                    endSelecting()
                }
            }
            Button(tr("Huỷ"), role: .cancel) { card.bin = [] }
        } message: { _ in
            Text(tr("Không lấy lại được. Ảnh đã lưu vào điện thoại vẫn còn."))
        }
        .confirmationDialog(tr("Sửa loại nào?"), isPresented: $askKind, titleVisibility: .visible) {
            Button(tr("%@ RAW", "\(chosenPhotos.filter { $0.kind == .raw }.count)")) {
                editing = EditBatch(items: chosenPhotos.filter { $0.kind == .raw })
            }
            Button(tr("%@ JPEG", "\(chosenPhotos.filter { $0.kind != .raw }.count)")) {
                editing = EditBatch(items: chosenPhotos.filter { $0.kind != .raw })
            }
            Button(tr("Huỷ"), role: .cancel) {}
        } message: {
            Text(tr("RAW và JPEG có công cụ khác nhau nên sửa riêng."))
        }
    }

    // MARK: Top

    private var header: some View {
        HStack(spacing: 14) {
            Text(tr("Thư viện")).font(.title.bold())
            Spacer()
            if !selecting {
                if source == .phone {
                    Button(tr("Dọn ảnh")) { cleaning = true }
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12).frame(height: 36)
                        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 9))
                        .buttonStyle(.plain)
                        .disabled(captures.items.count < 2)
                } else {
                    Button { card.refresh() } label: { Image(systemName: "arrow.clockwise").frame(width: 44, height: 44) }
                        .needsCamera(model.session != nil)
                        .accessibilityLabel(tr("Đọc lại thẻ"))
                }
            }
            Button(selecting ? tr("Xong") : tr("Chọn")) { if selecting { endSelecting() } else { selecting = true } }
                .font(.body.weight(.semibold)).foregroundStyle(theme.accent)
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }

    private var sourceSwitch: some View {
        HStack(spacing: 3) {
            sourceButton(.phone, tr("Trên điện thoại"))
            sourceButton(.card, newEntries.isEmpty ? tr("Trên thẻ") : tr("Trên thẻ, %@ mới", "\(newEntries.count)"))
        }
        .padding(3)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private func sourceButton(_ s: Source, _ title: String) -> some View {
        Button {
            source = s
            filter = .all
            selected = []
            if s == .card { model.prepareCard(); seedCard() }
        } label: {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(source == s ? Color(white: 0.3) : .clear, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(source == s ? .isSelected : [])
    }

    private var filterRow: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(source == .phone ? [Filter.all, .jpeg, .raw, .styled, .video] : [.all, .new, .jpeg, .raw, .video], id: \.self) { f in
                        ChoiceChip(title: name(f), isOn: filter == f, height: 36) { filter = f }
                    }
                }
                .padding(.leading, 16)
            }
            Menu {
                Picker(tr("Số cột"), selection: $gridColumns) {
                    ForEach(GridDensity.steps, id: \.self) { Text(tr("%@ cột", "\($0)")).tag($0) }
                }
                Button(allFolded ? tr("Mở tất cả ngày") : tr("Thu gọn tất cả ngày")) {
                    withAnimation(.easeInOut(duration: 0.2)) { folded = allFolded ? [] : Set(dayIDs) }
                }
                if source == .phone { Toggle(tr("Tự lưu ảnh mới vào Ảnh"), isOn: $captures.saveToPhotos) }
            } label: {
                Image(systemName: "square.grid.3x3").font(.system(size: 19)).frame(width: 44, height: 44)
            }
            .foregroundStyle(Palette.text)
            .accessibilityLabel(tr("Cách hiện lưới"))
            .padding(.trailing, 8)
        }
    }

    private func name(_ f: Filter) -> String {
        switch f {
        case .all: return tr("Tất cả")
        case .new: return tr("Mới")
        case .jpeg: return "JPEG"
        case .raw: return "RAW"
        case .styled: return "Style"
        case .video: return "Video"
        }
    }

    // MARK: Card

    @ViewBuilder
    private var cardBanner: some View {
        if let p = card.progress {
            banner(title: tr("Đang nhập %@/%@", "\(p.done)", "\(p.total)"), text: nil, value: Double(p.done) / Double(max(p.total, 1))) {
                Button(tr("Dừng")) { card.cancelImport() }.foregroundStyle(Palette.danger).font(.body.weight(.semibold))
            }
        } else if let n = card.listing {
            banner(title: tr("Đang đọc thẻ, %@ ảnh", "\(n)"), text: nil, value: nil) { ProgressView() }
        } else if !newEntries.isEmpty, !selecting {
            banner(title: tr("%@ ảnh chưa có trên điện thoại", "\(newEntries.count)"), text: linkName, value: nil) {
                Button { importing = ImportRequest(ids: Set(newEntries.map(\.id))) } label: {
                    Text(tr("Nhập %@", "\(newEntries.count)")).font(.body.weight(.bold))
                        .padding(.horizontal, 16).frame(height: 44)
                        .foregroundStyle(Palette.ink)
                        .background(theme.accent, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var linkName: String { card.isWiFi ? tr("Qua Wi-Fi, chậm hơn cáp") : tr("Qua cáp USB-C") }

    private func banner<T: View>(title: String, text: String?, value: Double?, @ViewBuilder trailing: () -> T) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                if let text { Text(text).font(.footnote).foregroundStyle(Palette.dim) }
                if let value { ProgressView(value: value).tint(theme.accent) }
            }
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.leading, 16).padding(.trailing, 12).padding(.vertical, 12)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 16).padding(.vertical, 6)
    }

    private func isOnPhone(_ e: CardBrowser.Entry) -> Bool {
        card.wasImported(e) || captures.hasImported(name: e.name, date: e.date)
    }

    private var newEntries: [CardBrowser.Entry] { card.entries.filter { !isOnPhone($0) && !card.bin.contains($0.id) } }

    private func seedCard() {
        guard !seededCard, let first = cardDays.first else { return }
        seededCard = true
        folded.formUnion(cardDays.map(\.id))
        folded.remove(first.id)
    }

    // MARK: Days

    private struct Day<T: Identifiable>: Identifiable where T.ID == String {
        let id: String
        let date: Date?
        let items: [T]
    }

    private var phoneDays: [Day<CapturedItem>] {
        let visible = captures.visibleItems.filter { i in
            switch filter {
            case .all, .new: return true
            case .jpeg: return (i.kind == .jpeg || i.kind == .heif) && !i.isStyledCopy
            case .raw: return i.kind == .raw
            case .styled: return i.isStyledCopy
            case .video: return i.kind == .video
            }
        }
        return DayGrouping.group(visible) { $0.date }.map { g in
            Day(id: "p" + (g.day.map { String($0.timeIntervalSince1970) } ?? "-"), date: g.day, items: g.items)
        }
    }

    private var cardDays: [Day<CardBrowser.Entry>] {
        guard source == .card else { return [] }
        let visible = card.entries.filter { e in
            guard !card.bin.contains(e.id) else { return false }
            switch filter {
            case .all, .styled: return true
            case .new: return !isOnPhone(e)
            case .jpeg: return e.kind == .jpeg || e.kind == .heif
            case .raw: return e.kind == .raw
            case .video: return e.kind == .video
            }
        }
        return DayGrouping.group(visible) { $0.date }.map { g in
            Day(id: "c" + (g.day.map { String($0.timeIntervalSince1970) } ?? "-"), date: g.day, items: g.items)
        }
    }

    private var dayIDs: [String] { source == .phone ? phoneDays.map(\.id) : cardDays.map(\.id) }
    private var allFolded: Bool { !dayIDs.isEmpty && dayIDs.allSatisfy { folded.contains($0) } }

    // MARK: Grid

    private var grid: some View {
        ScrollView {
            Group {
                if source == .phone {
                    let days = phoneDays
                    if days.isEmpty { empty(tr("Ảnh chụp và ảnh nhập từ thẻ sẽ hiện ở đây.")) }
                    dayList(days) { item in phoneCell(item) }
                } else {
                    let days = cardDays
                    if days.isEmpty, card.listing == nil {
                        if model.session == nil {
                            VStack(spacing: 14) {
                                empty(tr("Kết nối máy ảnh để xem thẻ nhớ."))
                                Button(tr("Kết nối")) { model.settings = .connection }
                                    .buttonStyle(MainButtonStyle()).padding(.horizontal, 60)
                            }
                        } else {
                            empty(filter == .all ? tr("Thẻ chưa có ảnh nào, hoặc máy ảnh đang đọc thẻ.") : tr("Không có ảnh nào khớp bộ lọc này."))
                        }
                    }
                    if let m = card.message { Text(m).font(.footnote).foregroundStyle(Palette.dim).padding(8) }
                    dayList(days) { entry in cardCell(entry) }
                }
            }
            .simultaneousGesture(MagnificationGesture()
                .onChanged { scale in
                    if pinchStart == nil { pinchStart = gridColumns }
                    let n = GridDensity.live(start: pinchStart ?? gridColumns, scale: scale)
                    if n != gridColumns { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { gridColumns = n } }
                }
                .onEnded { _ in pinchStart = nil })
            .padding(.bottom, 24)
        }
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(Palette.dim).multilineTextAlignment(.center)
            .padding(.horizontal, 32).padding(.top, 48).frame(maxWidth: .infinity)
    }

    private func dayList<T: Identifiable, C: View>(_ days: [Day<T>], @ViewBuilder cell: @escaping (T) -> C) -> some View where T.ID == String {
        LazyVStack(alignment: .leading, spacing: 4, pinnedViews: [.sectionHeaders]) {
            ForEach(days) { day in
                Section {
                    if !folded.contains(day.id) {
                        LazyVGrid(columns: GridDensity.columns(gridColumns), spacing: 2) {
                            ForEach(day.items) { cell($0).dragSelectCell($0.id) }
                        }
                    }
                } header: {
                    dayHeader(id: day.id, date: day.date, ids: day.items.map(\.id))
                }
            }
        }
        .dragSelect(enabled: selecting,
                    order: days.filter { !folded.contains($0.id) }.flatMap { $0.items.map(\.id) },
                    selection: $selected)
    }

    private func dayHeader(id: String, date: Date?, ids: [String]) -> some View {
        let shut = folded.contains(id)
        let whole = !ids.isEmpty && ids.allSatisfy { selected.contains($0) }
        return HStack {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if shut { folded.remove(id) } else { folded.insert(id) }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(dayName(date)).font(.headline)
                    Text("\(ids.count)").font(.footnote).foregroundStyle(Palette.dim)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(Palette.dim)
                        .rotationEffect(.degrees(shut ? -90 : 0))
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if selecting {
                Button(whole ? tr("Bỏ chọn ngày") : tr("Chọn cả ngày")) {
                    if whole { selected.subtract(ids) } else { selected.formUnion(ids) }
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(theme.accent)
            }
        }
        .padding(.horizontal, 16)
        .background(Palette.ground.opacity(0.94))
    }

    private func dayName(_ d: Date?) -> String {
        guard let d else { return tr("Không rõ ngày") }
        if Calendar.current.isDateInToday(d) { return tr("Hôm nay") }
        if Calendar.current.isDateInYesterday(d) { return tr("Hôm qua") }
        return CardPhotoViewer.dayFormatter.string(from: d)
    }

    private func mark(_ id: String) -> some View {
        let on = selected.contains(id)
        return Image(systemName: on ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 22, weight: .semibold))
            .symbolRenderingMode(on ? .palette : .monochrome)
            .foregroundStyle(on ? Palette.ink : .white, theme.accent)
            .shadow(color: .black.opacity(0.4), radius: 2)
            .padding(5)
    }

    private func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    private func phoneCell(_ item: CapturedItem) -> some View {
        Button { if selecting { toggle(item.id) } else { viewing = item } } label: {
            Thumbnail(item: item).overlay(alignment: .topTrailing) { if selecting { mark(item.id) } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(selected.contains(item.id) ? .isSelected : [])
    }

    private func cardCell(_ e: CardBrowser.Entry) -> some View {
        let have = isOnPhone(e)
        let kind = e.kind == .raw ? "RAW" : e.kind == .video ? "Video" : nil
        let tag = have ? (kind.map { "\($0), " + tr("đã có") } ?? tr("Đã có")) : kind
        return Button { if selecting { toggle(e.id) } else { viewingCard = e } } label: {
            Color.white.opacity(0.06)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let thumb = card.thumbnails[e.id] {
                        Image(uiImage: thumb).resizable().scaledToFill()
                    } else if e.kind == .video {
                        Image(systemName: "film").font(.title2).foregroundStyle(Palette.dim)
                    }
                }
                .clipped()
                .opacity(have ? 0.45 : 1)
                .overlay(alignment: .bottomLeading) {
                    if let tag {
                        Text(tag).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Palette.ground.opacity(0.8), in: RoundedRectangle(cornerRadius: 4)).padding(4)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if card.downloading.contains(e.id) { ProgressView().scaleEffect(0.7).padding(6) } else if selecting { mark(e.id) }
                }
        }
        .buttonStyle(.plain)
        .onAppear { card.loadThumbnail(e) }
        .accessibilityLabel(e.name)
        .accessibilityAddTraits(selected.contains(e.id) ? .isSelected : [])
    }

    // MARK: Selecting

    private var chosen: [CapturedItem] { captures.visibleItems.filter { selected.contains($0.id) } }
    private var chosenPhotos: [CapturedItem] { chosen.filter { $0.kind != .video } }

    private func endSelecting() {
        selecting = false
        selected = []
    }

    private var actionBar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(selected.isEmpty ? tr("Chạm hoặc vuốt qua ảnh để chọn") : tr("Đã chọn %@", "\(selected.count)"))
                .font(.footnote.weight(.semibold)).padding(.horizontal, 10)
            HStack(spacing: 0) {
                if source == .phone { phoneActions } else { cardActions }
            }
        }
        .padding(.vertical, 8).padding(.horizontal, 6)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 8).padding(.bottom, 6)
    }

    @ViewBuilder
    private var phoneActions: some View {
        NamedAction(title: tr("Chia sẻ"), icon: "square.and.arrow.up", disabled: chosen.isEmpty) {
            let list = chosen
            busy = true
            Task {
                var urls: [URL] = []
                for i in list { if let u = await captures.ensureLocal(i) { urls.append(u) } }
                busy = false
                shareURLs = urls
                sharing = !urls.isEmpty
            }
        }
        NamedAction(title: tr("So sánh"), icon: "rectangle.split.1x2", disabled: chosenPhotos.count < 2) {
            comparing = CompareBatch(items: chosenPhotos)
        }
        NamedAction(title: tr("Sửa"), icon: "slider.horizontal.3", disabled: chosenPhotos.isEmpty) {
            let raws = chosenPhotos.filter { $0.kind == .raw }.count
            if raws > 0, raws < chosenPhotos.count { askKind = true } else { editing = EditBatch(items: chosenPhotos) }
        }
        if chosen.contains(where: { !$0.inPhotos }) {
            NamedAction(title: tr("Lưu vào Ảnh"), icon: "square.and.arrow.down") {
                let list = chosen
                busy = true
                Task {
                    let n = await captures.saveItemsToPhotos(list)
                    busy = false
                    say(tr("Đã lưu %@ tệp vào Ảnh.", "\(n)"))
                    endSelecting()
                }
            }
        }
        NamedAction(title: tr("Xoá"), icon: "trash", color: Palette.danger, disabled: chosen.isEmpty) { deleteRequest = selected }
    }

    @ViewBuilder
    private var cardActions: some View {
        NamedAction(title: tr("Nhập"), icon: "square.and.arrow.down", color: theme.accent, disabled: selected.isEmpty) {
            importing = ImportRequest(ids: selected)
        }
        NamedAction(title: tr("Xoá"), icon: "trash", color: Palette.danger, disabled: selected.isEmpty || card.deleting) { cardDelete = selected }
    }

    /// After Compare or Clean up: photos removed there are deleted together, with one question.
    private func finishTool() {
        if captures.bin.isEmpty { endSelecting() } else { deleteRequest = [] }
    }

    private func say(_ text: String) {
        note = text
        Task {
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if note == text { note = nil }
        }
    }
}

struct EditBatch: Identifiable {
    let id = UUID()
    let items: [CapturedItem]
}

struct CompareBatch: Identifiable {
    let id = UUID()
    let items: [CapturedItem]
}

/// Size, and what to do with files that are already on the phone, before importing.
private struct ImportSheet: View {
    let ids: Set<String>
    let started: () -> Void
    @EnvironmentObject var card: CardBrowser
    @EnvironmentObject var captures: CaptureCoordinator
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SaveSize.storageKey) private var saveSize = SaveSize.full.rawValue
    @State private var again = false

    private var have: Set<String> {
        Set(card.entries.filter { ids.contains($0.id) && (card.wasImported($0) || captures.hasImported(name: $0.name, date: $0.date)) }.map(\.id))
    }

    var body: some View {
        let have = have
        let todo = again ? ids : ids.subtracting(have)
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(tr("Nhập %@ tệp", "\(todo.count)")).font(.title3.bold())
                Spacer()
                Button(tr("Huỷ")) { dismiss() }.frame(minHeight: 44)
            }
            .padding(.horizontal, 16)
            ChoiceRow(title: tr("Cỡ ảnh"), values: SaveSize.allCases.map(\.rawValue), selected: saveSize,
                      label: { SaveSize(rawValue: $0)?.label ?? "" }) { saveSize = $0 }
            if !have.isEmpty {
                ChoiceRow(title: tr("%@ tệp đã có trên điện thoại", "\(have.count)"), values: [false, true], selected: again,
                          label: { $0 ? tr("Nhập lại") : tr("Bỏ qua") }) { again = $0 }
            }
            Text(saveSize == SaveSize.full.rawValue ? tr("RAW và video luôn giữ nguyên.")
                 : tr("Nhẹ và nhanh hơn. Bản nhỏ của RAW dùng ảnh xem trước có sẵn, khoảng 1,7MP."))
                .font(.footnote).foregroundStyle(Palette.dim).padding(.horizontal, 16)
            Button(todo.isEmpty ? tr("Không có gì mới để nhập") : tr("Nhập")) {
                card.selected = todo
                card.importSelected(small: saveSize != SaveSize.full.rawValue) { url in await captures.importDownloaded(url: url) }
                started()
                dismiss()
            }
            .buttonStyle(MainButtonStyle())
            .disabled(todo.isEmpty || card.progress != nil)
            .padding(.horizontal, 16)
            Spacer(minLength: 0)
        }
        .padding(.top, 18)
        .foregroundStyle(Palette.text)
        .background(Palette.card.ignoresSafeArea())
        .presentationDetents([.height(360)])
        .preferredColorScheme(.dark)
    }
}
