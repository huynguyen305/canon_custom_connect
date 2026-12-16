import SwiftUI

/// Connection screen: USB-C (recommended) and Wi-Fi PTP/IP (experimental).
struct ConnectView: View {
    @EnvironmentObject var model: AppModel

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
                    Text("Cắm cáp từ cổng USB-C của EOS RP vào iPhone (iPhone 15 trở lên), hoặc qua Lightning to USB 3 Camera Adapter với iPhone cũ. Bật máy ảnh, rồi bấm nút trên. iOS sẽ hỏi quyền truy cập máy ảnh: chọn Cho phép.")
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("USB-C (khuyên dùng)")
                }
                Section {
                    TextField("IP của máy ảnh", text: $model.wifiHost)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                    Button {
                        Task { await model.connectWiFi() }
                    } label: {
                        Label("Kết nối Wi-Fi (thử nghiệm)", systemImage: "wifi")
                    }
                    Text("Wi-Fi của EOS RP chỉ chạy 2,4 GHz nên ảnh RAW có thể mất 10 đến 30 giây. Bước ghép đôi riêng của Canon chưa được công bố, nên chế độ này có thể không kết nối được. Xem README để biết lộ trình CCAPI.")
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("Wi-Fi (thử nghiệm)")
                }
                if model.session != nil {
                    Section {
                        Button(role: .destructive) { model.disconnect() } label: {
                            Label("Ngắt kết nối", systemImage: "xmark.circle")
                        }
                    }
                }
                Section {
                    Text("Muốn chụp không cần thẻ: trên máy ảnh vào Menu > Cài đặt chụp > Nhả màn trập không cần thẻ: Bật. Sau đó ở tab Chụp chọn nơi lưu: Điện thoại.")
                        .font(.caption)
                } header: {
                    Text("Mẹo")
                }
            }
            .navigationTitle("Kết nối")
        }
    }
}
