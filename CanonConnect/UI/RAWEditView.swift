import SwiftUI

struct RAWEditView: View {
    @StateObject var editor: RAWEditor
    @State private var exportMessage: String?

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Color.black
                if let img = editor.preview {
                    Image(uiImage: img).resizable().scaledToFit()
                } else {
                    ProgressView()
                }
            }
            .frame(maxHeight: 320)

            Form {
                Section(tr("Sáng tối")) {
                    slider(tr("Phơi sáng"), $editor.adjustments.exposure, -3...3)
                    slider(tr("Tương phản"), $editor.adjustments.contrast, -1...1)
                    slider(tr("Vùng sáng"), $editor.adjustments.highlights, -1...0)
                    slider(tr("Vùng tối"), $editor.adjustments.shadows, 0...1)
                }
                Section(tr("Màu")) {
                    slider(tr("Nhiệt độ (K)"), $editor.adjustments.temperature, 2000...12000)
                    slider("Tint", $editor.adjustments.tint, -150...150)
                    slider(tr("Bão hoà"), $editor.adjustments.saturation, 0...2)
                    slider("Vibrance", $editor.adjustments.vibrance, -1...1)
                }
                Section(tr("Đường cong")) {
                    ForEach(0..<5, id: \.self) { i in
                        slider(tr("Điểm %@%%", "\(i * 25)"), $editor.adjustments.curve[i], 0...1)
                    }
                }
                Section(tr("Chi tiết")) {
                    slider(tr("Độ nét"), $editor.adjustments.sharpness, 0...2)
                    slider(tr("Giảm nhiễu sáng"), $editor.adjustments.luminanceNR, 0...1)
                    slider(tr("Giảm nhiễu màu"), $editor.adjustments.colorNR, 0...1)
                }
                Section {
                    Button(tr("Xuất JPEG vào Ảnh")) {
                        Task {
                            do {
                                let url = try await editor.export()
                                exportMessage = tr("Đã lưu %@", "\(url.lastPathComponent)")
                            } catch {
                                exportMessage = tr("Xuất lỗi: %@", "\(error.localizedDescription)")
                            }
                        }
                    }
                    if let exportMessage { Text(exportMessage).font(.caption) }
                }
            }
        }
        .navigationTitle(editor.url.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { editor.renderPreview() }
        .onChange(of: editor.adjustments) { _ in editor.renderPreview() }
    }

    private func slider(_ title: String, _ value: Binding<Float>, _ range: ClosedRange<Float>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.caption)
                Spacer()
                Text(String(format: "%.2f", value.wrappedValue)).font(.caption.monospacedDigit())
            }
            Slider(value: value, in: range)
        }
    }
}
