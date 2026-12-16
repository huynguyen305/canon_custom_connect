import SwiftUI
import EOSCore

struct CaptureView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var looks: LookStore
    @EnvironmentObject var captures: CaptureCoordinator

    var body: some View {
        VStack(spacing: 8) {
            header
            liveView
            if let session = model.session {
                ExposureBar(session: session)
                controls(session)
            } else {
                Text("Vào tab Kết nối để nối máy ảnh qua cáp USB-C hoặc Wi-Fi.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
        .padding(.horizontal, 8)
    }

    private var header: some View {
        HStack {
            Circle().fill(model.session == nil ? Color.red : Color.green).frame(width: 8, height: 8)
            Text(model.status).font(.caption).lineLimit(1)
            Spacer()
            if captures.pending > 0 {
                Label("\(captures.pending)", systemImage: "arrow.down.circle").font(.caption)
            }
        }
        .padding(.top, 4)
    }

    private var liveView: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let img = model.liveImage {
                    Image(decorative: img, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .overlay(GridOverlay(style: model.grid))
                        .overlay(
                            GeometryReader { inner in
                                Color.clear.contentShape(Rectangle())
                                    .onTapGesture(coordinateSpace: .local) { p in
                                        let n = CGPoint(x: p.x / inner.size.width, y: p.y / inner.size.height)
                                        Task { await model.handleTap(at: n) }
                                    }
                            }
                        )
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "camera.viewfinder").font(.largeTitle)
                        Text("Live view đang tắt").font(.caption)
                    }
                    .foregroundStyle(.secondary)
                }
                if model.isRecording {
                    VStack {
                        HStack {
                            Label("REC", systemImage: "record.circle").foregroundStyle(.red).font(.caption.bold())
                            Spacer()
                        }
                        Spacer()
                    }
                    .padding(8)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(3.0 / 2.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func controls(_ session: CanonEOSSession) -> some View {
        VStack(spacing: 10) {
            HStack {
                Picker("Lưới", selection: $model.grid) {
                    ForEach(GridStyle.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.menu)
                Picker("Chạm", selection: $model.tapAction) {
                    ForEach(TapAction.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.menu)
                Toggle("Style", isOn: $model.previewLook).toggleStyle(.button)
            }
            .font(.caption)

            HStack(spacing: 24) {
                Button {
                    Task {
                        if session.isLiveViewOn {
                            await session.stopLiveView()
                        } else {
                            await session.startLiveView()
                        }
                    }
                } label: {
                    Image(systemName: session.isLiveViewOn ? "eye.slash" : "eye").font(.title2)
                }
                Button {
                    Task { await session.shoot() }
                } label: {
                    Circle().strokeBorder(.white, lineWidth: 4).frame(width: 68, height: 68)
                        .overlay(Circle().fill(.white).padding(8))
                }
                .accessibilityLabel("Chụp")
                Button {
                    Task { await model.toggleRecording() }
                } label: {
                    Image(systemName: model.isRecording ? "stop.circle.fill" : "video.circle").font(.title2)
                        .foregroundStyle(model.isRecording ? .red : .primary)
                }
                .disabled(!session.isLiveViewOn)
            }

            HStack {
                Text("Lưu ảnh:").font(.caption)
                Picker("Lưu ảnh", selection: Binding(
                    get: { session.destination },
                    set: { d in Task { await session.setDestination(d) } })) {
                    Text("Thẻ").tag(CanonCaptureDestination.card)
                    Text("Điện thoại").tag(CanonCaptureDestination.host)
                    Text("Cả hai (thử)").tag(CanonCaptureDestination.both)
                }
                .pickerStyle(.segmented)
            }
            Text("Style: \(looks.selection.name)").font(.caption2).foregroundStyle(.secondary)
            if let msg = captures.lastMessage ?? session.lastError {
                Text(msg).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }
}

/// Shutter, aperture, ISO, exposure compensation and white balance pickers.
/// Choices come from the camera's own "allowed values" list for the current mode.
struct ExposureBar: View {
    @ObservedObject var session: CanonEOSSession

    private let props: [(CanonProp, String)] = [
        (.shutterSpeed, "Tốc"), (.aperture, "Khẩu"), (.iso, "ISO"),
        (.exposureCompensation, "Bù"), (.whiteBalance, "WB"),
    ]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(props, id: \.0) { prop, title in
                Menu {
                    ForEach(session.allowed[prop] ?? [], id: \.self) { v in
                        Button(CanonValues.label(prop: prop, value: v)) {
                            Task { await session.set(prop, v) }
                        }
                    }
                } label: {
                    VStack(spacing: 2) {
                        Text(title).font(.caption2).foregroundStyle(.secondary)
                        Text(session.label(prop)).font(.caption.monospacedDigit()).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08)))
                }
                .disabled((session.allowed[prop] ?? []).isEmpty)
            }
        }
    }
}
