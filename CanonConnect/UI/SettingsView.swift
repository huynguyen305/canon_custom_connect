import SwiftUI
import EOSCore

/// Settings, full screen over the tabs: the camera connection, theme color, then short groups.
/// Opens straight on a page when the caller asks for one (the connection from the shooting screen).
struct SettingsView: View {
    let start: SettingsPage
    @State private var page: SettingsPage
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var looks: LookStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var theme = Theme.shared

    @AppStorage(L10n.storageKey) private var language = AppLanguage.en.rawValue
    @AppStorage(SaveSize.storageKey) private var saveSize = SaveSize.full.rawValue
    @AppStorage(ExifDisplay.viewerKey) private var exifOverlay = true
    @AppStorage(ExifDisplay.thumbsKey) private var exifOnThumbs = false
    @AppStorage(PhotoSaver.albumKey) private var importAlbum = false

    init(start: SettingsPage) {
        self.start = start
        _page = State(initialValue: start)
    }

    var body: some View {
        VStack(spacing: 0) {
            ToolBarRow(title: title, subtitle: nil, leading: page == start ? tr("Đóng") : tr("Cài đặt"),
                       onLeading: { if page == start { dismiss() } else { page = .main } }) { EmptyView() }
            switch page {
            case .main: main
            case .connection: ConnectionPage(connected: { if start == .connection { dismiss() } else { page = .main } })
            case .storage: StoragePage()
            case .diagnostics: DiagnosticsView()
            }
        }
        .foregroundStyle(Palette.text)
        .background(Palette.ground.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    private var title: String {
        switch page {
        case .main: return tr("Cài đặt")
        case .connection: return tr("Kết nối")
        case .storage: return tr("Bộ nhớ")
        case .diagnostics: return tr("Nhật ký chẩn đoán")
        }
    }

    private var main: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                cameraCard
                themeCard
                group(tr("Lưu ảnh")) {
                    pick(tr("Cỡ ảnh"), tr("Cho JPEG mới chụp và ảnh nhập từ thẻ. RAW giữ nguyên."), $saveSize, SaveSize.allCases.map(\.rawValue)) {
                        SaveSize(rawValue: $0)?.label ?? ""
                    }
                    pick(tr("Sau khi chụp, lưu"), tr("Bản style dùng style đang chọn."), $looks.saveMode, StyleSaveMode.allCases) { tr($0.label) }
                    flip(tr("Thêm vào album %@", PhotoSaver.albumName), tr("Để chuyển sang Thư viện chia sẻ nhanh hơn trong app Ảnh."), $importAlbum)
                }
                group(tr("Xem ảnh")) {
                    flip(tr("Thông số chụp trên ảnh"), tr("Tốc độ, khẩu độ, ISO, tiêu cự."), $exifOverlay)
                    flip(tr("Thông số trên hình nhỏ"), tr("Chỉ hiện khi đã có sẵn."), $exifOnThumbs)
                }
                group(tr("Máy ảnh")) {
                    pick(tr("Máy ảnh tự tắt"), tr("Trả lại cài đặt cũ khi anh ngắt kết nối."), $model.cameraSleep, CameraSleep.allCases) { $0.label }
                    flip(tr("Wi-Fi: live view mượt hơn"), tr("Bù lại, thông số cập nhật chậm hơn."), $model.preferFrameRate)
                }
                group(tr("Ứng dụng")) {
                    pick(tr("Ngôn ngữ"), nil, languageChoice, AppLanguage.allCases) { $0.label }
                    open(tr("Bộ nhớ"), tr("Dọn bộ nhớ đệm và bản trùng.")) { page = .storage }
                    open(tr("Nhật ký chẩn đoán"), tr("Để gửi khi có lỗi.")) { page = .diagnostics }
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 32)
        }
    }

    private var languageChoice: Binding<AppLanguage> {
        Binding(get: { AppLanguage(rawValue: language) ?? .en }, set: { lang in
            L10n.apply(lang)
            language = lang.rawValue
            model.languageChanged()
        })
    }

    private var cameraCard: some View {
        Button { page = .connection } label: {
            HStack(spacing: 12) {
                Circle().fill(model.session == nil ? Palette.dim : Palette.focus).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.session?.transport.displayName ?? tr("Chưa có máy ảnh")).font(.headline)
                    Text(model.session == nil ? tr("Nối bằng cáp hoặc Wi-Fi") : model.isWiFi ? "Wi-Fi" : "USB-C")
                        .font(.footnote).foregroundStyle(Palette.dim)
                }
                Spacer()
                Text(model.session == nil ? tr("Kết nối") : tr("Quản lý")).font(.subheadline.weight(.semibold)).foregroundStyle(theme.accent)
            }
            .padding(16)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private var themeCard: some View {
        VStack(spacing: 10) {
            HStack {
                Text(tr("Màu chủ đạo")).font(.body.weight(.semibold))
                Spacer()
                Text(theme.name).font(.subheadline).foregroundStyle(Palette.dim)
            }
            HStack(spacing: 0) {
                ForEach(Theme.presets) { p in
                    Button { theme.hex = p.hex } label: {
                        Circle().fill(Color(uiColor: UIColor(hex: p.hex))).frame(width: 34, height: 34)
                            .padding(3)
                            .overlay(Circle().stroke(theme.hex == p.hex ? Palette.text : .clear, lineWidth: 2))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr(p.name))
                    .accessibilityAddTraits(theme.hex == p.hex ? .isSelected : [])
                }
                ColorPicker(tr("Tự chọn màu"), selection: Binding(get: { theme.accent }, set: { theme.setCustom($0) }), supportsOpacity: false)
                    .labelsHidden()
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .padding(16)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: Rows

    private func group<C: View>(_ name: String, @ViewBuilder rows: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).font(.headline)
            VStack(spacing: 0) { rows() }.background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func label(_ name: String, _ text: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.body.weight(.medium))
            if let text { Text(text).font(.footnote).foregroundStyle(Palette.dim) }
        }
        .multilineTextAlignment(.leading)
    }

    private func flip(_ name: String, _ text: String?, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) { label(name, text) }.tint(theme.accent)
            .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 58)
    }

    private func pick<V: Hashable>(_ name: String, _ text: String?, _ value: Binding<V>, _ all: [V], _ title: @escaping (V) -> String) -> some View {
        Menu {
            Picker(name, selection: value) { ForEach(all, id: \.self) { Text(title($0)).tag($0) } }
        } label: {
            HStack(spacing: 12) {
                label(name, text)
                Spacer(minLength: 0)
                Text(title(value.wrappedValue)).font(.subheadline.weight(.semibold)).foregroundStyle(theme.accent)
                    .multilineTextAlignment(.trailing)
            }
            .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func open(_ name: String, _ text: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                label(name, text)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Palette.dim)
            }
            .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Connected: what is connected, and Disconnect. Not connected: Wi-Fi in three steps, the cable,
/// and the camera's address as a fallback.
private struct ConnectionPage: View {
    let connected: () -> Void
    @EnvironmentObject var model: AppModel
    @ObservedObject private var theme = Theme.shared
    @State private var forgot = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let s = model.session {
                    Text(s.transport.displayName).font(.title.bold())
                    Text(model.status).font(.subheadline).foregroundStyle(Palette.dim)
                    Button(tr("Ngắt kết nối")) { Task { await model.disconnectRestoringCamera() } }
                        .buttonStyle(MainButtonStyle(fill: Palette.panel, text: Palette.danger))
                } else {
                    offline
                }
            }
            .padding(16)
        }
        .onChange(of: model.session == nil) { gone in if !gone { connected() } }
    }

    @ViewBuilder
    private var offline: some View {
        Text(tr("Kết nối qua Wi-Fi")).font(.title.bold())
        step(1, tr("Trên máy ảnh"), tr("Menu, Wireless communication settings, Wi-Fi function, Remote control (EOS Utility), Easy connection."))
        step(2, tr("Trên iPhone"), tr("Cài đặt, Wi-Fi: chọn mạng tên máy ảnh và nhập mật khẩu hiện trên màn hình máy ảnh."))
        step(3, tr("Quay lại đây"), tr("Bấm Tìm máy ảnh. Khi máy ảnh hỏi kết nối với %@, bấm OK.", PTPIPTransport.friendlyName))
        Text(model.status).font(.footnote).foregroundStyle(Palette.dim)
        if model.wifiBusy { search }
        if model.reconnecting {
            HStack {
                ProgressView().tint(theme.accent)
                Text(tr("Đang chờ máy ảnh bật lại")).font(.subheadline)
                Spacer()
                Button(tr("Dừng")) { model.stopReconnecting() }.foregroundStyle(Palette.danger).frame(minHeight: 44)
            }
        }
        Button(model.wifiBusy ? tr("Đang tìm…") : tr("Tìm máy ảnh")) { Task { await model.findCameraOnWiFi() } }
            .buttonStyle(MainButtonStyle()).disabled(model.wifiBusy)
        Button(tr("Dùng cáp USB-C")) { model.connectUSB() }
            .buttonStyle(MainButtonStyle(fill: Palette.panel, text: Palette.text))
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Không tìm thấy máy ảnh?")).font(.body.weight(.semibold))
            Text(tr("Nhập địa chỉ IP hiện trên màn hình máy ảnh.")).font(.footnote).foregroundStyle(Palette.dim)
            HStack(spacing: 8) {
                TextField("192.168.1.2", text: $model.wifiHost)
                    .keyboardType(.decimalPad).autocorrectionDisabled()
                    .padding(.horizontal, 14).frame(height: 46)
                    .background(Palette.ground, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.dim.opacity(0.5), lineWidth: 1))
                    .accessibilityLabel(tr("Địa chỉ IP máy ảnh"))
                Button(tr("Kết nối")) { Task { await model.connectWiFi() } }
                    .font(.body.weight(.semibold)).padding(.horizontal, 16).frame(height: 46)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: 10))
                    .buttonStyle(.plain)
                    .disabled(model.wifiBusy || model.wifiHost.isEmpty)
            }
        }
        .padding(16)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
        Button(forgot ? tr("Đã quên ghép đôi") : tr("Quên ghép đôi")) { model.forgetWiFiPairing(); forgot = true }
            .font(.body.weight(.semibold)).foregroundStyle(Palette.danger)
            .frame(maxWidth: .infinity, minHeight: 46)
            .disabled(forgot)
    }

    /// "12/253" from the model as a bar; a plain bar while the camera is asked to pair.
    @ViewBuilder
    private var search: some View {
        let n = (model.wifiProgress ?? "").split(separator: "/").compactMap { Double($0) }
        if n.count == 2, n[1] > 0 {
            ProgressView(value: min(n[0], n[1]), total: n[1]).tint(theme.accent)
        } else {
            ProgressView().tint(theme.accent).frame(maxWidth: .infinity)
        }
    }

    private func step(_ n: Int, _ head: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(n)").font(.subheadline.bold()).foregroundStyle(Palette.ink)
                .frame(width: 30, height: 30).background(theme.accent, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(head).font(.body.weight(.semibold))
                Text(text).font(.subheadline).foregroundStyle(Palette.dim)
            }
        }
    }
}

/// What the app keeps on the phone, and what can be cleared safely.
private struct StoragePage: View {
    @EnvironmentObject var captures: CaptureCoordinator
    @AppStorage(StorageCleaner.autoKey) private var weekly = true
    @ObservedObject private var theme = Theme.shared
    @State private var usage: StorageCleaner.Usage?
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(usage.map { tr("Đang dùng %@", mb($0.appOnly + $0.caches)) } ?? tr("Đang tính…")).font(.title.bold())
                if let u = usage {
                    let total = Double(max(u.appOnly + u.caches, 1))
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            Palette.text.frame(width: geo.size.width * Double(u.appOnly) / total)
                            theme.accent
                        }
                    }
                    .frame(height: 18).clipShape(Capsule())
                    .accessibilityHidden(true)
                }
                row(Palette.text, tr("Ảnh chỉ có trong app"), usage?.appOnly, tr("Không bao giờ bị xoá tự động."), nil)
                row(theme.accent, tr("Bộ nhớ đệm"), usage?.caches, tr("App đọc lại được khi cần."), tr("Dọn")) {
                    let freed = await StorageCleaner.clearCaches()
                    message = tr("Đã giải phóng %@.", mb(freed))
                }
                row(Palette.dim, tr("Bản trùng với Ảnh"), nil, tr("Tệp trong app đã có sẵn trong Ảnh."), tr("Dọn")) {
                    let r = await captures.removeDuplicateCopies()
                    message = r.count == 0 ? tr("Không có bản trùng nào.") : tr("Đã bỏ %@ bản trùng, giải phóng %@.", "\(r.count)", mb(r.bytes))
                }
                if busy { ProgressView().tint(theme.accent) }
                if let message { Text(message).font(.subheadline) }
                Toggle(isOn: $weekly) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tr("Tự dọn hằng tuần")).font(.body.weight(.medium))
                        Text(StorageCleaner.lastCleanup.map { tr("Lần dọn gần nhất: %@", PhotoMeta.dateFormatter.string(from: $0)) } ?? tr("Chưa dọn lần nào."))
                            .font(.footnote).foregroundStyle(Palette.dim)
                    }
                }
                .tint(theme.accent)
            }
            .padding(16)
        }
        .task { usage = await StorageCleaner.usage() }
    }

    private func mb(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    private func row(_ color: Color, _ name: String, _ bytes: Int64?, _ text: String, _ button: String?,
                     run: @escaping () async -> Void = {}) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 4).fill(color).frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(bytes.map { "\(name), \(mb($0))" } ?? name).font(.body.weight(.semibold))
                Text(text).font(.footnote).foregroundStyle(Palette.dim)
            }
            Spacer(minLength: 0)
            if let button {
                Button(button) {
                    busy = true
                    Task {
                        await run()
                        usage = await StorageCleaner.usage()
                        busy = false
                    }
                }
                .font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(height: 44)
                .background(Palette.panel, in: RoundedRectangle(cornerRadius: 10))
                .buttonStyle(.plain)
                .disabled(busy)
            }
        }
    }
}

/// Shows the in-app diagnostic log and lets the user share it as a text file.
struct DiagnosticsView: View {
    @ObservedObject private var theme = Theme.shared
    @EnvironmentObject var model: AppModel
    @State private var text = DebugLog.snapshot()
    @State private var fileURL: URL?
    @State private var sampling = false

    var body: some View {
        VStack(spacing: 12) {
            if let s = model.session {
                Button {
                    sampling = true
                    Task {
                        if !s.isLiveViewOn { await s.setLiveOutput(.both) }
                        await s.captureLevelSample()
                        sampling = false
                        refresh()
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sampling ? tr("Đang ghi… nghiêng máy ảnh qua lại") : tr("Ghi dữ liệu cân bằng của máy ảnh (20 giây)")).font(.body.weight(.semibold))
                        Text(tr("Nghiêng máy ảnh trái, phải, chúc xuống và ngóc lên trong lúc ghi.")).font(.footnote).foregroundStyle(Palette.dim)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Palette.panel, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .disabled(sampling)
            }
            ScrollView {
                Text(text.isEmpty ? tr("Chưa có gì. Kết nối máy ảnh và dùng thử vài chức năng.") : text)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 14))
            HStack(spacing: 8) {
                Button(tr("Làm mới")) { refresh() }.buttonStyle(MainButtonStyle(fill: Palette.panel, text: Palette.text))
                if let fileURL {
                    ShareLink(item: fileURL) { Text(tr("Chia sẻ nhật ký")) }.buttonStyle(MainButtonStyle())
                }
            }
        }
        .padding(16)
        .onAppear { refresh() }
    }

    private func refresh() {
        text = DebugLog.snapshot()
        fileURL = DebugLog.exportFile()
    }
}
