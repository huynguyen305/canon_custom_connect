import SwiftUI

/// Connection screen. The app connects over a USB-C cable only: wireless modes were removed
/// in 0.3 because the EOS RP's Wi-Fi pairing could not be made to work reliably.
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
                    Text("Cắm cáp từ cổng USB-C của EOS RP vào iPhone, bật máy ảnh rồi bấm nút trên. Lần đầu iOS hỏi quyền: chọn Cho phép.")
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("Cáp USB-C")
                }

                if model.session != nil {
                    Section {
                        Button(role: .destructive) { model.disconnect() } label: {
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
