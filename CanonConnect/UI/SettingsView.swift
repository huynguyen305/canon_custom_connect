import SwiftUI

/// Settings tab: camera connection (USB-C cable, or Wi-Fi in the camera's "Remote control
/// (EOS Utility)" mode), camera power, the app's language and diagnostics.
struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(L10n.storageKey) private var language = AppLanguage.en.rawValue
    @AppStorage(SaveSize.storageKey) private var saveSize = SaveSize.full.rawValue
    @EnvironmentObject var captures: CaptureCoordinator
    @AppStorage(StorageCleaner.autoKey) private var autoCleanup = true
    @AppStorage(ExifDisplay.viewerKey) private var exifOverlay = true
    @AppStorage(ExifDisplay.thumbsKey) private var exifOnThumbs = false
    @AppStorage(SimilarGroups.thresholdKey) private var similarity = SimilarGroups.defaultThreshold
    @AppStorage(PhotoSaver.albumKey) private var importAlbum = false
    @State private var usage: StorageCleaner.Usage?
    @State private var cleaning = false
    @State private var cleanMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("Kết nối máy ảnh")) {
                    HStack(spacing: 10) {
                        Image(systemName: statusSymbol)
                            .foregroundStyle(model.session != nil ? .green : .secondary)
                        Text(model.status).font(.callout)
                    }
                    if model.reconnecting {
                        HStack {
                            ProgressView()
                            Text(tr("Đang chờ máy ảnh bật lại")).font(.callout)
                            Spacer()
                            Button(tr("Dừng")) { model.stopReconnecting() }
                        }
                    }
                    if model.session != nil {
                        Button(role: .destructive) { Task { await model.disconnectRestoringCamera() } } label: {
                            Label(tr("Ngắt kết nối"), systemImage: "xmark.circle")
                        }
                    }
                }

                Section {
                    Button { model.connectUSB() } label: {
                        Label(tr("Kết nối qua cáp USB-C"), systemImage: "cable.connector")
                    }
                } header: {
                    InfoHeader(title: tr("Cáp USB-C"), info: tr("Cắm cáp từ cổng USB-C của EOS RP vào iPhone, bật máy ảnh rồi bấm Kết nối. Lần đầu iOS hỏi quyền: chọn Cho phép. Cáp nhanh và ổn định nhất."))
                }

                Section {
                    Button {
                        Task { await model.findCameraOnWiFi() }
                    } label: {
                        HStack {
                            Label(tr("Tìm máy ảnh trên Wi-Fi"), systemImage: "wifi")
                            Spacer()
                            if model.wifiBusy { ProgressView() }
                            if let p = model.wifiProgress { Text(p).font(.caption).monospacedDigit() }
                        }
                    }
                    .disabled(model.wifiBusy)
                    HStack {
                        TextField(tr("Địa chỉ IP máy ảnh"), text: $model.wifiHost)
                            .keyboardType(.decimalPad)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button(tr("Kết nối")) { Task { await model.connectWiFi() } }
                            .disabled(model.wifiBusy || model.wifiHost.isEmpty)
                    }
                    Button(tr("Quên ghép đôi"), role: .destructive) { model.forgetWiFiPairing() }
                } header: {
                    InfoHeader(title: "Wi-Fi", info: tr("Ghép đôi lần đầu:\n1. Trên máy ảnh: Menu > Wireless communication settings > Wi-Fi settings > Wi-Fi: Enable.\n2. Wi-Fi function > Remote control (EOS Utility) > Easy connection.\n3. Trên iPhone vào Cài đặt > Wi-Fi, chọn mạng máy ảnh hiện và nhập mật khẩu.\n4. Bấm Tìm máy ảnh trên Wi-Fi. Lần đầu iOS hỏi quyền mạng cục bộ: chọn Cho phép.\n5. Máy ảnh hỏi kết nối với \"%@\": bấm OK.\n\nLần sau chỉ cần chọn lại EOS Utility trên máy ảnh rồi bấm Kết nối. Qua Wi-Fi mọi thứ vẫn chạy nhưng chậm hơn cáp. Không dùng chế độ Smartphone của Camera Connect. Quên ghép đôi khiến máy ảnh hỏi lại ở lần sau.", PTPIPTransport.friendlyName))
                }

                Section {
                    Picker(selection: $model.cameraSleep) {
                        ForEach(CameraSleep.allCases) { Text($0.label).tag($0) }
                    } label: {
                        Label(tr("Máy ảnh tự tắt"), systemImage: "powersleep")
                    }
                } header: {
                    InfoHeader(title: tr("Nguồn máy ảnh"), info: tr("Đổi cài đặt tự tắt (Auto power off) của máy ảnh trong lúc nối với app. Bấm Ngắt kết nối thì app trả lại cài đặt cũ; nếu mất kết nối giữa chừng, app trả lại ở lần nối sau khi anh chọn lại \"Theo cài đặt máy ảnh\". Không tự tắt tốn pin hơn."))
                }

                Section {
                    Picker(selection: $saveSize) {
                        ForEach(SaveSize.allCases) { Text($0.label).tag($0.rawValue) }
                    } label: {
                        Label(tr("Cỡ ảnh lưu về điện thoại"), systemImage: "photo.badge.arrow.down")
                    }
                } header: {
                    InfoHeader(title: tr("Ảnh"), info: tr("Áp dụng cho ảnh JPEG mới chụp và ảnh lưu từ thẻ, qua cáp hay Wi-Fi. Ảnh nhỏ lưu nhanh hơn và tốn ít dung lượng hơn; app vẫn giữ thông tin chụp (ngày, ống kính, thông số). RAW và video luôn giữ nguyên. Khi lưu RAW từ thẻ ở cỡ nhỏ, app dùng ảnh xem trước có sẵn trong RAW (khoảng 1,7MP) nên không tải cả tệp. Ở màn Thẻ, nút Lưu nguyên bản vẫn còn."))
                }

                Section {
                    LabeledContent(tr("Thư viện"), value: tr("Thư viện cá nhân"))
                    Toggle(tr("Thêm vào album “%@”", PhotoSaver.albumName), isOn: $importAlbum)
                } header: {
                    InfoHeader(title: tr("Lưu vào Ảnh"), info: tr("iOS không cho app lưu thẳng vào Thư viện chia sẻ iCloud: mọi ảnh app lưu đều vào thư viện cá nhân. Bật album để gom ảnh mới vào một chỗ, rồi trong app Ảnh mở album, chọn tất cả và bấm Chuyển sang Thư viện chia sẻ."))
                } footer: {
                    Text(tr("Muốn chuyển sang Thư viện chia sẻ: mở album trong app Ảnh, Chọn, chọn tất cả, rồi Chuyển sang Thư viện chia sẻ."))
                }

                Section {
                    Toggle(tr("Hiện ISO, tốc độ, khẩu khi xem ảnh"), isOn: $exifOverlay)
                    Toggle(tr("Hiện thông số trên hình nhỏ"), isOn: $exifOnThumbs)
                    VStack(alignment: .leading) {
                        Text(tr("Độ giống để gom nhóm ảnh")).font(.subheadline)
                        Slider(value: $similarity, in: 0.2...0.9) {
                            Text(tr("Độ giống"))
                        } minimumValueLabel: { Text(tr("Chặt")).font(.caption2) } maximumValueLabel: { Text(tr("Lỏng")).font(.caption2) }
                    }
                } header: {
                    InfoHeader(title: tr("Xem ảnh"), info: tr("Thông số chụp hiện ở góc ảnh như Lightroom. Hình nhỏ chỉ hiện thông số đã có sẵn, không tải lại tệp. Độ giống quyết định ảnh nào bị gom chung nhóm ở mục Ảnh giống nhau: chặt chỉ gom ảnh gần như y hệt, lỏng gom cả ảnh cùng cảnh khác bố cục."))
                }

                Section {
                    LabeledContent(tr("Ảnh chỉ có trong app"), value: usage.map { mb($0.appOnly) } ?? "…")
                    LabeledContent(tr("Bộ nhớ đệm"), value: usage.map { mb($0.caches) } ?? "…")
                    Button {
                        cleaning = true
                        Task {
                            let freed = await StorageCleaner.clearCaches()
                            cleanMessage = tr("Đã giải phóng %@.", mb(freed))
                            usage = await StorageCleaner.usage()
                            cleaning = false
                        }
                    } label: {
                        Label(tr("Dọn bộ nhớ đệm"), systemImage: "trash")
                    }
                    .disabled(cleaning)
                    Button {
                        cleaning = true
                        Task {
                            let r = await captures.removeDuplicateCopies()
                            cleanMessage = r.count == 0 ? tr("Không có bản trùng nào.")
                                : tr("Đã bỏ %@ bản trùng, giải phóng %@.", "\(r.count)", mb(r.bytes))
                            usage = await StorageCleaner.usage()
                            cleaning = false
                        }
                    } label: {
                        Label(tr("Dọn bản trùng với Ảnh"), systemImage: "square.on.square.dashed")
                    }
                    .disabled(cleaning)
                    Toggle(tr("Tự dọn hằng tuần"), isOn: $autoCleanup)
                    if cleaning { ProgressView() }
                    if let cleanMessage { Text(cleanMessage).font(.caption) }
                } header: {
                    InfoHeader(title: tr("Bộ nhớ"), info: tr("Dọn bộ nhớ đệm chỉ xoá những thứ app đọc lại được: bản sao của ảnh trong Ảnh dùng để xem hay chỉnh, hình nhỏ của thẻ nhớ và tệp tạm. Ảnh chỉ có trong app không bao giờ bị xoá tự động. Tự dọn hằng tuần chạy khi mở app, bỏ những bộ nhớ đệm không dùng trong 7 ngày."))
                } footer: {
                    Text(StorageCleaner.lastCleanup.map { tr("Lần dọn gần nhất: %@", PhotoMeta.dateFormatter.string(from: $0)) } ?? tr("Chưa dọn lần nào."))
                }
                .task { usage = await StorageCleaner.usage() }

                Section {
                    Picker(selection: Binding(
                        get: { AppLanguage(rawValue: language) ?? .en },
                        set: { lang in
                            L10n.apply(lang)
                            language = lang.rawValue
                            model.languageChanged()
                        })) {
                        ForEach(AppLanguage.allCases) { Text($0.label).tag($0) }
                    } label: {
                        Label(tr("Ngôn ngữ"), systemImage: "globe")
                    }
                } header: {
                    InfoHeader(title: tr("Ứng dụng"), info: tr("Đổi ngôn ngữ của app. Các hộp thoại của iOS (như hỏi quyền) theo ngôn ngữ mới sau khi mở lại app."))
                }

                Section {
                    NavigationLink {
                        DiagnosticsView()
                    } label: {
                        Label(tr("Nhật ký chẩn đoán"), systemImage: "doc.text.magnifyingglass")
                    }
                } header: {
                    InfoHeader(title: tr("Hỗ trợ"), info: tr("Nhật ký ghi lại lệnh gửi máy ảnh và dữ liệu máy trả về. Khi có lỗi, mở nhật ký và bấm Chia sẻ để gửi file. Mẹo chụp không cần thẻ: trên máy ảnh bật Menu > Nhả màn trập không cần thẻ, rồi ở màn Chụp bấm bánh răng và chọn Lưu ảnh vào Điện thoại."))
                }
            }
            .navigationTitle(tr("Cài đặt"))
        }
    }

    private func mb(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private var statusSymbol: String {
        guard let s = model.session else { return model.reconnecting ? "wifi.exclamationmark" : "circle.slash" }
        return s.transport.kind == .wifi ? "wifi" : "cable.connector"
    }
}

/// Section title with an (i) button; the notes that used to sit under each section show in a
/// small popover when it is tapped, so the screen stays short.
struct InfoHeader: View {
    let title: String
    let info: String
    @State private var show = false

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Button { show = true } label: { Image(systemName: "info.circle") }
                .textCase(nil)
                .popover(isPresented: $show) {
                    ScrollView {
                        Text(info).font(.callout).padding().frame(maxWidth: 360, alignment: .leading)
                    }
                    .modifier(CompactPopover())
                }
                .accessibilityLabel(tr("Giải thích về %@", "\(title)"))
        }
    }
}

/// On iPhone a popover becomes a sheet; from iOS 16.4 it can stay a small bubble.
private struct CompactPopover: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationCompactAdaptation(.popover)
        } else {
            content.presentationDetents([.medium])
        }
    }
}

/// Shows the in-app diagnostic log and lets the user share it as a text file.
struct DiagnosticsView: View {
    @EnvironmentObject var model: AppModel
    @State private var text = DebugLog.snapshot()
    @State private var fileURL: URL?
    @State private var sampling = false

    var body: some View {
        ScrollView {
            if let s = model.session {
                VStack(alignment: .leading, spacing: 6) {
                    Button {
                        sampling = true
                        Task {
                            if !s.isLiveViewOn { await s.setLiveOutput(.both) }
                            await s.captureLevelSample()
                            sampling = false
                            refresh()
                        }
                    } label: {
                        Label(sampling ? tr("Đang ghi… nghiêng máy ảnh qua lại") : tr("Ghi dữ liệu cân bằng của máy ảnh (20 giây)"),
                              systemImage: "level")
                    }
                    .disabled(sampling)
                    Text(tr("Bấm, rồi trong 20 giây nghiêng máy ảnh sang trái, sang phải, chúc xuống và ngóc lên. Xong thì chia sẻ nhật ký để giải mã dữ liệu cân bằng của Canon."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(8)
            }
            Text(text.isEmpty ? tr("Chưa có gì. Kết nối máy ảnh và dùng thử vài chức năng.") : text)
                .font(.system(size: 10, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
        }
        .navigationTitle(tr("Nhật ký"))
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button(tr("Làm mới")) { refresh() }
                if let fileURL {
                    ShareLink(item: fileURL) { Image(systemName: "square.and.arrow.up") }
                }
            }
        }
        .onAppear { refresh() }
    }

    private func refresh() {
        text = DebugLog.snapshot()
        fileURL = DebugLog.exportFile()
    }
}
