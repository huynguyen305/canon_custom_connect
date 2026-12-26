import SwiftUI

/// RAW development screen, laid out like a desktop RAW editor: profile, light, colour,
/// presence, curve, detail, denoise and optics, with a live histogram.
struct RAWEditView: View {
    @StateObject var editor: RAWEditor
    @EnvironmentObject var captures: CaptureCoordinator
    @State private var exportMessage: String?
    @State private var exporting = false
    @State private var showOriginal = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                Color.black
                if let img = (showOriginal ? editor.original : nil) ?? editor.preview {
                    Image(uiImage: img).resizable().scaledToFit()
                } else {
                    ProgressView().tint(.white)
                }
                if let h = editor.histogram {
                    HistogramView(histogram: h)
                        .frame(width: 120, height: 56)
                        .padding(8)
                }
                if showOriginal {
                    Text(tr("GỐC")).font(.caption2.bold()).padding(4)
                        .background(.black.opacity(0.6)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(8)
                }
            }
            .frame(maxHeight: 340)
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 0.15, pressing: { showOriginal = $0 }, perform: {})

            Form {
                Section {
                    Picker(tr("Hồ sơ màu"), selection: $editor.adjustments.profile) {
                        ForEach(RAWProfile.allCases) { Text($0.label).tag($0) }
                    }
                    HStack {
                        Button(tr("Tự động")) { editor.autoTone() }
                        Spacer()
                        Button(tr("Sao chép")) { editor.copySettings() }
                        Spacer()
                        Button(tr("Dán")) { editor.pasteSettings() }.disabled(RAWAdjustments.clipboard == nil)
                        Spacer()
                        Button(tr("Đặt lại"), role: .destructive) { editor.reset() }
                    }
                    .buttonStyle(.borderless)
                }
                Section(tr("Sáng tối")) {
                    slider(tr("Phơi sáng"), $editor.adjustments.exposure, -3...3)
                    slider(tr("Tương phản"), $editor.adjustments.contrast, -1...1)
                    slider(tr("Vùng sáng"), $editor.adjustments.highlights, -1...0)
                    slider(tr("Vùng tối"), $editor.adjustments.shadows, 0...1)
                    slider(tr("Trắng"), $editor.adjustments.whites, -1...1)
                    slider(tr("Đen"), $editor.adjustments.blacks, -1...1)
                }
                Section(tr("Màu")) {
                    slider(tr("Nhiệt độ (K)"), Binding(get: { editor.adjustments.temperature ?? editor.asShotTemperature },
                                                      set: { editor.adjustments.temperature = $0 }), 2000...12000)
                    slider("Tint", Binding(get: { editor.adjustments.tint ?? editor.asShotTint },
                                           set: { editor.adjustments.tint = $0 }), -150...150)
                    slider("Vibrance", $editor.adjustments.vibrance, -1...1)
                    slider(tr("Bão hoà"), $editor.adjustments.saturation, 0...2)
                    Toggle(tr("Thêm style màu đang chọn"), isOn: $editor.adjustments.applyStyle)
                }
                Section(tr("Độ trong")) {
                    slider(tr("Độ rõ (Clarity)"), $editor.adjustments.clarity, 0...1)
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
                    slider(tr("Mức khử nhiễu"), $editor.adjustments.denoise, 0...1)
                    slider(tr("Giữ chi tiết"), $editor.adjustments.denoiseDetail, 0...1)
                    slider(tr("Nhiễu màu"), $editor.adjustments.denoiseColor, 0...1)
                    HStack {
                        if let n = editor.noise {
                            Text(tr("Nhiễu đo được (mịn / thô): %@", String(format: "%.2f%% / %.2f%%", n.sigma * 100, n.coarse * 100))).font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text(tr("Đang đo nhiễu…")).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(tr("Gợi ý theo ISO")) { editor.suggestDenoise() }.buttonStyle(.borderless)
                    }
                } header: {
                    Text(editor.iso.map { tr("Khử nhiễu chuyên sâu · ISO %@", "\($0)") } ?? tr("Khử nhiễu chuyên sâu"))
                } footer: {
                    Text(tr("App đo nhiễu thật của ảnh này ở 100% rồi chỉ làm mịn đúng mức nhiễu đó ở từng lớp chi tiết, nên giữ được nhiều chi tiết nhất. Từ ISO 6400 trở lên được bật sẵn với mức hợp với ISO. Mức 50% là bỏ đúng lượng nhiễu đo được. Giữ ngón tay trên ảnh để so với bản gốc."))
                }
                Section(tr("Ống kính")) {
                    Toggle(tr("Sửa méo và tối góc ống kính"), isOn: $editor.adjustments.lensCorrection)
                }
                Section {
                    Button { export(heif: false) } label: { Label(tr("Xuất JPEG vào Ảnh"), systemImage: "square.and.arrow.up") }
                        .disabled(exporting)
                    Button { export(heif: true) } label: { Label(tr("Xuất HEIF vào Ảnh"), systemImage: "square.and.arrow.up") }
                        .disabled(exporting)
                    if exporting { ProgressView() }
                    if let exportMessage { Text(exportMessage).font(.caption) }
                }
            }
        }
        .navigationTitle(editor.url.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { editor.renderPreview() }
        .onChange(of: editor.adjustments) { _ in editor.renderPreview() }
    }

    private func export(heif: Bool) {
        exporting = true
        Task {
            do {
                let name = try await editor.export(captures: captures, heif: heif)
                exportMessage = tr("Đã lưu %@", "\(name)")
            } catch {
                exportMessage = tr("Xuất lỗi: %@", "\(error.localizedDescription)")
            }
            exporting = false
        }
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

/// Red, green, blue and brightness histogram, as in a RAW editor.
struct HistogramView: View {
    let histogram: Histogram

    var body: some View {
        Canvas { ctx, size in
            let channels: [([Int], Color)] = [(histogram.red, .red), (histogram.green, .green),
                                              (histogram.blue, .blue), (histogram.luma, .white)]
            let peak = Double(channels.flatMap { $0.0.dropFirst().dropLast() }.max() ?? 1)
            for (bins, color) in channels {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                for (i, c) in bins.enumerated() {
                    let x = size.width * CGFloat(i) / 255
                    let y = size.height * (1 - CGFloat(min(1, Double(c) / max(peak, 1))))
                    path.addLine(to: CGPoint(x: x, y: y))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                ctx.fill(path, with: .color(color.opacity(color == .white ? 0.35 : 0.45)))
            }
        }
        .background(Color.black.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
