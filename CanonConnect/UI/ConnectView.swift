import SwiftUI

/// Connection screen: USB-C cable, or Wi-Fi in the camera's "Remote control (EOS Utility)" mode.
/// Wi-Fi came back in 0.5 with the discovery step EOS Utility performs before pairing.
struct ConnectView: View {
    @EnvironmentObject var model: AppModel
    @State private var showWiFiHelp = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(model.status).font(.callout)
                }
                Section {
                    Button {
                        model.connectUSB()
                    } label: {
                        Label("Kết nối qua cáp USB-C", systemImage: "cable.connector")
                    }
                    Text("Cắm cáp từ cổng USB-C của EOS RP vào iPhone, bật máy ảnh rồi bấm nút trên. Lần đầu iOS hỏi quyền: chọn Cho phép.")
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("Cáp USB-C")
                }

                if model.reconnecting {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Đang chờ máy ảnh bật lại. Khi máy lên Wi-Fi, app tự nối tiếp, không cần ghép đôi lại.")
                                .font(.callout)
                        }
                        Button("Dừng chờ", role: .cancel) { model.stopReconnecting() }
                    }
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
                    DisclosureGroup("Cách ghép đôi lần đầu", isExpanded: $showWiFiHelp) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("1. Trên máy ảnh: Menu > Wireless communication settings > Wi-Fi settings > Wi-Fi: Enable.")
                            Text("2. Chọn Wi-Fi function > Remote control (EOS Utility) > Easy connection (máy ảnh tự phát Wi-Fi).")
                            Text("3. Máy ảnh hiện tên mạng (SSID) và mật khẩu. Trên iPhone vào Cài đặt > Wi-Fi, chọn mạng đó và nhập mật khẩu.")
                            Text("4. Quay lại app, bấm Tìm máy ảnh trên Wi-Fi. Lần đầu iOS hỏi quyền mạng cục bộ: chọn Cho phép.")
                            Text("5. Khi máy ảnh hỏi có kết nối với thiết bị \"\(PTPIPTransport.friendlyName)\" không, bấm OK trên máy ảnh.")
                            Text("Lần sau chỉ cần chọn lại EOS Utility trên máy ảnh, vào đúng Wi-Fi rồi bấm Kết nối.")
                        }
                        .font(.caption)
                    }
                    Button("Quên ghép đôi") { model.forgetWiFiPairing() }
                        .font(.caption)
                } header: {
                    Text("Wi-Fi")
                } footer: {
                    Text("Qua Wi-Fi ảnh vẫn tự về và live view vẫn chạy nhưng chậm hơn cáp. Xem ảnh trên thẻ chỉ dùng được qua cáp. Không dùng chế độ Smartphone của Camera Connect.")
                }

                Section {
                    Picker("Máy ảnh tự tắt", selection: $model.cameraSleep) {
                        ForEach(CameraSleep.allCases) { Text($0.label).tag($0) }
                    }
                } header: {
                    Text("Nguồn máy ảnh")
                } footer: {
                    Text("Đổi cài đặt tự tắt (Auto power off) của máy ảnh trong lúc nối với app. Bấm Ngắt kết nối thì app trả lại cài đặt cũ; nếu mất kết nối giữa chừng, app trả lại ở lần nối sau khi anh chọn lại \"Theo cài đặt máy ảnh\". Không tự tắt sẽ tốn pin hơn.")
                }

                if model.session != nil {
                    Section {
                        Button(role: .destructive) { Task { await model.disconnectRestoringCamera() } } label: {
                            Label("Ngắt kết nối", systemImage: "xmark.circle")
                        }
                    }
                }
                Section {
                    NavigationLink {
                        DiagnosticsView()
                    } label: {
                        Label("Nhật ký chẩn đoán", systemImage: "doc.text.magnifyingglass")
                    }
                } footer: {
                    Text("Ghi lại lệnh gửi máy ảnh và dữ liệu máy trả về. Khi có lỗi, anh bấm Chia sẻ trong đó để gửi file cho người sửa app.")
                }
                Section {
                    Text("Muốn chụp không cần thẻ: trên máy ảnh vào Menu > Cài đặt chụp > Nhả màn trập không cần thẻ: Bật. Sau đó ở màn Chụp bấm bánh răng và chọn Lưu ảnh vào Điện thoại.")
                        .font(.caption)
                } header: {
                    Text("Mẹo")
                }
            }
            .navigationTitle("Kết nối")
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
