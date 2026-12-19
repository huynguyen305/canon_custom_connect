import SwiftUI

/// Connection screen: USB-C cable, or Wi-Fi in the camera's "Remote control (EOS Utility)" mode.
/// Wi-Fi came back in 0.5 with the discovery step EOS Utility performs before pairing.
struct ConnectView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: statusSymbol)
                            .foregroundStyle(model.session != nil ? .green : .secondary)
                        Text(model.status).font(.callout)
                    }
                    if model.reconnecting {
                        HStack {
                            ProgressView()
                            Text("Đang chờ máy ảnh bật lại").font(.callout)
                            Spacer()
                            Button("Dừng") { model.stopReconnecting() }
                        }
                    }
                    if model.session != nil {
                        Button(role: .destructive) { Task { await model.disconnectRestoringCamera() } } label: {
                            Label("Ngắt kết nối", systemImage: "xmark.circle")
                        }
                    }
                }

                Section {
                    Button { model.connectUSB() } label: {
                        Label("Kết nối qua cáp USB-C", systemImage: "cable.connector")
                    }
                } header: {
                    InfoHeader(title: "Cáp USB-C", info: "Cắm cáp từ cổng USB-C của EOS RP vào iPhone, bật máy ảnh rồi bấm Kết nối. Lần đầu iOS hỏi quyền: chọn Cho phép. Cáp nhanh và ổn định nhất.")
                }

                Section {
                    Button {
                        Task { await model.findCameraOnWiFi() }
                    } label: {
                        HStack {
                            Label("Tìm máy ảnh trên Wi-Fi", systemImage: "wifi")
                            Spacer()
                            if model.wifiBusy { ProgressView() }
                            if let p = model.wifiProgress { Text(p).font(.caption).monospacedDigit() }
                        }
                    }
                    .disabled(model.wifiBusy)
                    HStack {
                        TextField("Địa chỉ IP máy ảnh", text: $model.wifiHost)
                            .keyboardType(.decimalPad)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Kết nối") { Task { await model.connectWiFi() } }
                            .disabled(model.wifiBusy || model.wifiHost.isEmpty)
                    }
                    Button("Quên ghép đôi", role: .destructive) { model.forgetWiFiPairing() }
                } header: {
                    InfoHeader(title: "Wi-Fi", info: """
                    Ghép đôi lần đầu:
                    1. Trên máy ảnh: Menu > Wireless communication settings > Wi-Fi settings > Wi-Fi: Enable.
                    2. Wi-Fi function > Remote control (EOS Utility) > Easy connection.
                    3. Trên iPhone vào Cài đặt > Wi-Fi, chọn mạng máy ảnh hiện và nhập mật khẩu.
                    4. Bấm Tìm máy ảnh trên Wi-Fi. Lần đầu iOS hỏi quyền mạng cục bộ: chọn Cho phép.
                    5. Máy ảnh hỏi kết nối với "\(PTPIPTransport.friendlyName)": bấm OK.

                    Lần sau chỉ cần chọn lại EOS Utility trên máy ảnh rồi bấm Kết nối. Qua Wi-Fi mọi thứ vẫn chạy nhưng chậm hơn cáp. Không dùng chế độ Smartphone của Camera Connect. Quên ghép đôi khiến máy ảnh hỏi lại ở lần sau.
                    """)
                }

                Section {
                    Picker(selection: $model.cameraSleep) {
                        ForEach(CameraSleep.allCases) { Text($0.label).tag($0) }
                    } label: {
                        Label("Máy ảnh tự tắt", systemImage: "powersleep")
                    }
                } header: {
                    InfoHeader(title: "Nguồn máy ảnh", info: "Đổi cài đặt tự tắt (Auto power off) của máy ảnh trong lúc nối với app. Bấm Ngắt kết nối thì app trả lại cài đặt cũ; nếu mất kết nối giữa chừng, app trả lại ở lần nối sau khi anh chọn lại \"Theo cài đặt máy ảnh\". Không tự tắt tốn pin hơn.")
                }

                Section {
                    NavigationLink {
                        DiagnosticsView()
                    } label: {
                        Label("Nhật ký chẩn đoán", systemImage: "doc.text.magnifyingglass")
                    }
                } header: {
                    InfoHeader(title: "Hỗ trợ", info: "Nhật ký ghi lại lệnh gửi máy ảnh và dữ liệu máy trả về. Khi có lỗi, mở nhật ký và bấm Chia sẻ để gửi file. Mẹo chụp không cần thẻ: trên máy ảnh bật Menu > Nhả màn trập không cần thẻ, rồi ở màn Chụp bấm bánh răng và chọn Lưu ảnh vào Điện thoại.")
                }
            }
            .navigationTitle("Kết nối")
        }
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
                .accessibilityLabel("Giải thích về \(title)")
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
                        Label(sampling ? "Đang ghi… nghiêng máy ảnh qua lại" : "Ghi dữ liệu cân bằng của máy ảnh (20 giây)",
                              systemImage: "level")
                    }
                    .disabled(sampling)
                    Text("Bấm, rồi trong 20 giây nghiêng máy ảnh sang trái, sang phải, chúc xuống và ngóc lên. Xong thì chia sẻ nhật ký để giải mã dữ liệu cân bằng của Canon.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(8)
            }
            Text(text.isEmpty ? "Chưa có gì. Kết nối máy ảnh và dùng thử vài chức năng." : text)
                .font(.system(size: 10, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
        }
        .navigationTitle("Nhật ký")
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button("Làm mới") { refresh() }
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
