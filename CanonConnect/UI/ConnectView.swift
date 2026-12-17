import SwiftUI

/// Connection screen: USB-C (recommended), Wi-Fi through the camera's "EOS Utility" mode
/// with a step-by-step guide, and a read-only Bluetooth probe.
struct ConnectView: View {
    @EnvironmentObject var model: AppModel
    @State private var showGuide = false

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
                    Text("USB-C (khuyên dùng)")
                }

                Section {
                    Button {
                        showGuide = true
                    } label: {
                        Label("Cách bật Wi-Fi trên EOS RP", systemImage: "list.number")
                    }
                    Button {
                        Task { await model.findCameraOnWiFi() }
                    } label: {
                        HStack {
                            Label("Tự tìm máy ảnh và kết nối", systemImage: "wifi")
                            if model.wifiScanning { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(model.wifiScanning)
                    HStack {
                        TextField("IP máy ảnh", text: $model.wifiHost)
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)
                        Button("Nối IP này") { Task { await model.connectWiFi() } }
                    }
                    Text("Wi-Fi của EOS RP chạy 2,4 GHz nên chậm hơn cáp: JPEG vài giây, RAW có thể 10 đến 30 giây. Chế độ này vẫn là thử nghiệm.")
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("Wi-Fi (thử nghiệm)")
                }

                Section {
                    BluetoothProbeView(scanner: model.bluetooth)
                } header: {
                    Text("Bluetooth (chỉ dò, thử nghiệm)")
                } footer: {
                    Text("Canon chưa công bố lệnh bật Wi-Fi qua Bluetooth, nên app chưa thể bật Wi-Fi giùm anh. Phần này chỉ tìm máy ảnh và ghi lại các dịch vụ Bluetooth của nó vào nhật ký, không ghi gì vào máy ảnh và không ảnh hưởng ghép đôi với Camera Connect.")
                }

                if model.session != nil {
                    Section {
                        Button(role: .destructive) { model.disconnect() } label: {
                            Label("Ngắt kết nối", systemImage: "xmark.circle")
                        }
                    }
                }
                Section {
                    Text("Muốn chụp không cần thẻ: trên máy ảnh vào Menu > Cài đặt chụp > Nhả màn trập không cần thẻ: Bật. Sau đó ở màn Chụp bấm biểu tượng thẻ nhớ ở trên cùng và chọn Điện thoại.")
                        .font(.caption)
                } header: {
                    Text("Mẹo")
                }
            }
            .navigationTitle("Kết nối")
            .sheet(isPresented: $showGuide) { WiFiGuideView() }
        }
    }
}

/// Step-by-step guide for the camera's own "connect to EOS Utility" mode. The camera creates
/// its own Wi-Fi network, the iPhone joins it, and the app connects like EOS Utility would.
struct WiFiGuideView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private let steps: [String] = [
        "Trên máy ảnh: MENU > tab Cài đặt không dây (biểu tượng sóng) > Cài đặt Wi-Fi > Wi-Fi: Bật.",
        "Cũng trong tab đó chọn Chức năng Wi-Fi, rồi chọn biểu tượng máy tính có chữ \"Điều khiển từ xa (EOS Utility)\".",
        "Chọn Đăng ký thiết bị để kết nối (hoặc Thêm thiết bị). Nếu máy hỏi cách kết nối, chọn Kết nối dễ dàng (máy ảnh tự phát Wi-Fi).",
        "Máy ảnh hiện tên mạng (SSID) và mật khẩu. Giữ nguyên màn hình đó.",
        "Trên iPhone: Cài đặt > Wi-Fi, chọn đúng SSID đó và nhập mật khẩu. iPhone có thể báo \"Không có Internet\": vẫn giữ kết nối.",
        "Quay lại app, bấm \"Tự tìm máy ảnh và kết nối\". Lần đầu iOS hỏi quyền Mạng cục bộ: chọn Cho phép.",
        "Nếu máy ảnh hiện thông báo ghép đôi hoặc hỏi xác nhận, bấm OK trên máy ảnh.",
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(i + 1)").font(.headline).frame(width: 22)
                            Text(step).font(.callout)
                        }
                    }
                } footer: {
                    Text("Tên menu có thể hơi khác tùy ngôn ngữ và phiên bản firmware. Từ lần sau, vào Chức năng Wi-Fi > EOS Utility và chọn lại thiết bị đã lưu là được.")
                }
                Section {
                    Text("Bước ghép đôi riêng của Canon chưa được công bố. App gửi tên iPhone và một mã định danh cố định giống EOS Utility, nhưng em chưa thử được trên RP. Nếu không nối được, anh mở Xcode > Devices > Open Console, lọc chữ CanonConnect và gửi em các dòng ptp.")
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("Nếu không được")
                }
            }
            .navigationTitle("Bật Wi-Fi trên EOS RP")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tìm máy ảnh") {
                        dismiss()
                        Task { await model.findCameraOnWiFi() }
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
    }
}

struct BluetoothProbeView: View {
    @ObservedObject var scanner: CanonBLEScanner

    var body: some View {
        Button {
            if scanner.isScanning { scanner.stopScan() } else { scanner.startScan() }
        } label: {
            HStack {
                Label(scanner.isScanning ? "Dừng tìm" : "Tìm máy ảnh qua Bluetooth", systemImage: "dot.radiowaves.left.and.right")
                if scanner.isScanning { Spacer(); ProgressView() }
            }
        }
        Text(scanner.state).font(.caption).foregroundStyle(.secondary)
        ForEach(scanner.found) { item in
            Button {
                scanner.inspect(item)
            } label: {
                HStack {
                    Text(item.name)
                    Spacer()
                    Text("\(item.rssi) dBm").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        if !scanner.details.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(scanner.details.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.system(size: 10, design: .monospaced))
                }
            }
            .textSelection(.enabled)
        }
    }
}
