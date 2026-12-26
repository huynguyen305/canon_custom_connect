import SwiftUI
import UIKit
import EOSCore

/// Remote shooting screen laid out like Canon's own phone app: a top bar (back, magnify,
/// mirror, settings), battery and shots left, live view with AF corner marks, and a dark control
/// panel with the last photo, AF button, shutter, photo/video switch and two rows of settings.
/// In landscape the bar moves to the left edge and the panel to the right.
struct CaptureView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var activeParam: CanonProp?
    @State private var expanded = true
    @State private var showSettings = false

    private var isLandscape: Bool { verticalSizeClass == .compact }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if isLandscape { landscape } else { portrait }
        }
        .toolbar(.hidden, for: .tabBar)
        .statusBarHidden(isLandscape)
        .sheet(isPresented: $showSettings) { CaptureSettingsSheet() }
        .onAppear { startLiveViewIfNeeded() }
        .onChange(of: model.session?.transport.displayName) { _ in startLiveViewIfNeeded() }
        .onDisappear {
            if let s = model.session, !model.isRecording {
                Task { await s.stopLiveView() }
            }
        }
    }

    /// Canon's app opens straight into live view; do the same when a camera is connected,
    /// on the screen the user picked (phone, camera, or both).
    private func startLiveViewIfNeeded() {
        guard let s = model.session, !s.isLiveViewOn else { return }
        let output = model.liveOutput
        Task { await s.setLiveOutput(output) }
    }

    // MARK: Layouts

    private var portrait: some View {
        VStack(spacing: 0) {
            HStack(spacing: 26) {
                BackButton()
                Spacer()
                LiveOutputMenu().needsCamera(model.session != nil)
                ZoomButton().needsCamera(model.session != nil)
                MirrorButton()
                SettingsButton(show: $showSettings)
            }
            .padding(.horizontal, 20)
            .frame(height: 52)
            StatusLine()
                .padding(.horizontal, 16)
                .frame(height: 30)
            Spacer(minLength: 0)
            LiveViewPane(showStatusInside: false)
            Spacer(minLength: 0)
            if expanded, let session = model.session, let prop = activeParam {
                dial(session, prop)
                    .background(Color.black.opacity(0.85))
            }
            VStack(spacing: 14) {
                HStack {
                    LastCaptureButton()
                    Spacer()
                    AFButton().needsCamera(model.session != nil)
                    Spacer()
                    ShutterButton().needsCamera(model.session != nil)
                    Spacer()
                    PhotoVideoSwitch().needsCamera(model.session != nil)
                    Spacer()
                    Button {
                        withAnimation {
                            expanded.toggle()
                            // Folding the panel also closes the open dial.
                            if !expanded { activeParam = nil }
                        }
                    } label: {
                        Image(systemName: expanded ? "chevron.down" : "chevron.up")
                            .font(.system(size: 20, weight: .semibold))
                            .frame(width: 34, height: 44)
                    }
                    .foregroundStyle(.white)
                }
                .padding(.horizontal, 18)
                if expanded {
                    if let session = model.session {
                        ExposureRow(session: session, active: $activeParam, vertical: false)
                        SettingsRow(session: session, active: $activeParam, vertical: false)
                    } else {
                        notConnected
                    }
                }
            }
            .padding(.top, 16)
            .padding(.bottom, 10)
            .background(Color(white: 0.06).ignoresSafeArea(edges: .bottom))
        }
    }

    private var landscape: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                BackButton()
                Spacer()
                LiveOutputMenu().needsCamera(model.session != nil)
                Spacer().frame(height: 26)
                ZoomButton().needsCamera(model.session != nil)
                Spacer().frame(height: 26)
                MirrorButton()
                Spacer().frame(height: 26)
                SettingsButton(show: $showSettings)
            }
            .frame(width: 64)
            .padding(.vertical, 18)
            ZStack(alignment: .bottom) {
                LiveViewPane(showStatusInside: true)
                if expanded, let session = model.session, let prop = activeParam {
                    dial(session, prop)
                        .background(Color.black.opacity(0.7))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 6) {
                VStack(spacing: 0) {
                    LastCaptureButton()
                    Spacer()
                    PhotoVideoSwitch().needsCamera(model.session != nil)
                    Spacer()
                    ShutterButton().needsCamera(model.session != nil)
                    Spacer()
                    AFButton().needsCamera(model.session != nil)
                    Spacer()
                    Button {
                        withAnimation {
                            expanded.toggle()
                            // Folding the panel also closes the open dial.
                            if !expanded { activeParam = nil }
                        }
                    } label: {
                        Image(systemName: expanded ? "chevron.right" : "chevron.left")
                            .font(.system(size: 20, weight: .semibold))
                            .frame(width: 44, height: 34)
                    }
                    .foregroundStyle(.white)
                }
                .frame(width: 84)
                if expanded {
                    if let session = model.session {
                        ExposureRow(session: session, active: $activeParam, vertical: true)
                        SettingsRow(session: session, active: $activeParam, vertical: true)
                    } else {
                        notConnected.frame(width: 120)
                    }
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 8)
            .background(Color(white: 0.06).ignoresSafeArea())
        }
    }

    private var notConnected: some View {
        Button {
            model.selectedTab = .connect
        } label: {
            Label(tr("Chưa nối máy ảnh. Cắm cáp USB-C rồi mở Cài đặt"), systemImage: "cable.connector")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 16)
    }

    private func dial(_ session: CanonEOSSession, _ prop: CanonProp) -> some View {
        ValueDial(values: session.options(for: prop), current: session.values[prop],
                  label: { trLabel(prop: prop, value: $0) },
                  icon: SettingIcon.has(prop) ? { v, on in AnyView(SettingIcon(prop: prop, value: v, highlighted: on)) } : nil) { v in
            Task { await session.set(prop, v) }
        }
        .id(prop)
    }
}

// MARK: - Top bar buttons

private struct BackButton: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Button { model.selectedTab = .gallery } label: {
            Image(systemName: "chevron.left").font(.system(size: 26, weight: .medium))
                .frame(width: 44, height: 44)
        }
        .foregroundStyle(.white)
        .accessibilityLabel(tr("Quay lại"))
    }
}

/// Where live view shows: on the phone only, on the camera only, or on both. With "both" the
/// camera's own screen stays on, so its buttons and dials can be used while shooting from the phone.
private struct LiveOutputMenu: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Menu {
            Picker("Live view", selection: $model.liveOutput) {
                Label(tr("Trên điện thoại"), systemImage: "iphone").tag(CanonEVFOutput.host)
                Label(tr("Trên máy ảnh"), systemImage: "camera").tag(CanonEVFOutput.camera)
                Label(tr("Cả hai"), systemImage: "rectangle.on.rectangle").tag(CanonEVFOutput.both)
            }
        } label: {
            Image(systemName: Self.symbol(model.liveOutput))
                .font(.system(size: 24))
                .frame(width: 44, height: 44)
                .foregroundStyle(.white)
        }
        .accessibilityLabel(tr("Chọn nơi hiện live view"))
    }

    static func symbol(_ o: CanonEVFOutput) -> String {
        switch o {
        case .host: return "iphone"
        case .camera: return "camera"
        case .both: return "rectangle.on.rectangle"
        }
    }
}

/// Magnifies live view on the camera (1x, 5x, 10x) to check focus.
private struct ZoomButton: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let s = model.session { Inner(session: s) } else { ZoomButton.icon(zoom: 1).opacity(0.4) }
    }
    private struct Inner: View {
        @ObservedObject var session: CanonEOSSession
        var body: some View {
            Button { Task { await session.cycleZoom() } } label: { ZoomButton.icon(zoom: session.zoom) }
                .disabled(!session.isLiveViewOn)
                .accessibilityLabel(tr("Phóng to live view"))
        }
    }
    static func icon(zoom: UInt32) -> some View {
        ZStack {
            Image(systemName: "viewfinder").font(.system(size: 30, weight: .regular))
            if zoom > 1 {
                Text("\(zoom)x").font(.system(size: 11, weight: .bold))
            } else {
                RoundedRectangle(cornerRadius: 1).frame(width: 14, height: 14)
            }
        }
        .foregroundStyle(.white)
        .frame(width: 44, height: 44)
    }
}

private struct MirrorButton: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Button { model.mirrorLiveView.toggle() } label: {
            Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                .font(.system(size: 24))
                .frame(width: 44, height: 44)
                .foregroundStyle(model.mirrorLiveView ? Color.yellow : Color.white)
        }
        .accessibilityLabel(tr("Lật ngang live view"))
    }
}

private struct SettingsButton: View {
    @Binding var show: Bool
    var body: some View {
        Button { show = true } label: {
            Image(systemName: "gearshape.fill").font(.system(size: 26))
                .frame(width: 44, height: 44)
        }
        .foregroundStyle(.white)
        .accessibilityLabel(tr("Cài đặt chụp"))
    }
}

/// Battery and shots left, like Canon's "battery [5394]" line, plus pending downloads.
private struct StatusLine: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var captures: CaptureCoordinator

    var body: some View {
        HStack(spacing: 14) {
            if let s = model.session {
                Inner(session: s)
            } else {
                Text(model.status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if captures.pending > 0 {
                Label("\(captures.pending)", systemImage: "arrow.down.circle")
                    .font(.caption).foregroundStyle(.white)
            }
        }
    }

    struct Inner: View {
        @ObservedObject var session: CanonEOSSession
        var body: some View {
            HStack(spacing: 14) {
                BatteryIndicator(percent: session.batteryPercent, coarse: session.batteryIsCoarse)
                if let shots = session.values[.availableShots] {
                    Text("[\(shots)]")
                }
                if session.destination != .card {
                    Image(systemName: "iphone")
                }
            }
            .font(.system(size: 15, weight: .regular).monospacedDigit())
            .foregroundStyle(.white)
        }
    }
}

// MARK: - Live view

/// Only this view watches the frames, so a new frame redraws the picture and nothing else.
struct LiveFrameLayer: View {
    @ObservedObject var feed: LiveFeed
    let mirrored: Bool

    var body: some View {
        if let img = feed.image {
            Image(decorative: img, scale: 1).resizable()
                .scaleEffect(x: mirrored ? -1 : 1, y: 1)
        }
    }
}

struct LiveViewPane: View {
    @EnvironmentObject var model: AppModel
    var showStatusInside: Bool

    var body: some View {
        GeometryReader { geo in
            let aspect = model.liveAspect
            let rect = Self.fit(aspect: aspect, in: geo.size)
            ZStack {
                Color.black
                if model.hasLiveImage {
                    LiveFrameLayer(feed: model.feed, mirrored: model.mirrorLiveView)
                } else {
                    VStack(spacing: 6) {
                        if model.reconnecting {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "camera.viewfinder").font(.largeTitle)
                        }
                        Text(model.reconnecting ? tr("Máy ảnh đã tắt hoặc mất Wi-Fi.\nĐang chờ máy bật lại để nối tiếp…") :
                                model.session == nil ? tr("Chưa kết nối") :
                                (model.liveOutput == .camera ? tr("Live view đang hiện trên máy ảnh") : tr("Đang mở live view…")))
                            .font(.caption)
                    }
                    .foregroundStyle(.secondary)
                }
                GridOverlay(style: model.grid)
                CornerMarks()
                if let session = model.session {
                    if model.showInfoOverlay { CanonInfoOverlay(session: session) }
                    if model.showCameraLevel { CameraLevelOverlay(session: session) }
                    if showStatusInside {
                        StatusLine.Inner(session: session)
                            .shadow(color: .black, radius: 1.5)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .padding(.leading, 14).padding(.top, 8)
                    }
                }
                if let session = model.session {
                    CameraAFOverlay(session: session, mirrored: model.mirrorLiveView)
                }
                if let mark = model.focusMark {
                    FocusBox(state: mark.state)
                        .position(x: mark.point.x * rect.width, y: mark.point.y * rect.height)
                        .id(mark.id)
                }
                if model.isRecording, let s = model.session {
                    RecordingBadge(session: s)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, 10)
                }
                Toast(session: model.session)
            }
            .frame(width: rect.width, height: rect.height)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { p in
                guard model.hasLiveImage else { return }
                // Tap position on the camera image: undo the on-screen mirror.
                let x = model.mirrorLiveView ? 1 - p.x / rect.width : p.x / rect.width
                Task { await model.handleTap(at: CGPoint(x: x, y: p.y / rect.height)) }
            }
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .aspectRatio(3.0 / 2.0, contentMode: .fit)
    }

    static func fit(aspect: CGFloat, in size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return .zero }
        if size.width / size.height > aspect {
            return CGSize(width: size.height * aspect, height: size.height)
        }
        return CGSize(width: size.width, height: size.width / aspect)
    }
}

/// The four white corner marks Canon draws around the AF area.
private struct CornerMarks: View {
    var body: some View {
        Canvas { ctx, size in
            let inset: CGFloat = size.width * 0.064
            let len: CGFloat = min(size.width, size.height) * 0.06
            let r = CGRect(x: inset, y: inset * 0.6, width: size.width - inset * 2, height: size.height - inset * 1.2)
            var p = Path()
            for (corner, dx, dy) in [(CGPoint(x: r.minX, y: r.minY), 1.0, 1.0), (CGPoint(x: r.maxX, y: r.minY), -1.0, 1.0),
                                     (CGPoint(x: r.minX, y: r.maxY), 1.0, -1.0), (CGPoint(x: r.maxX, y: r.maxY), -1.0, -1.0)] {
                p.move(to: CGPoint(x: corner.x + len * dx, y: corner.y))
                p.addLine(to: corner)
                p.addLine(to: CGPoint(x: corner.x, y: corner.y + len * dy))
            }
            ctx.stroke(p, with: .color(.black.opacity(0.5)), lineWidth: 4)
            ctx.stroke(p, with: .color(.white), lineWidth: 2)
        }
        .allowsHitTesting(false)
    }
}

/// "REC 00:12 · 960×640 · 24 fps": recording time and what the live view stream really delivers.
private struct RecordingBadge: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var session: CanonEOSSession

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let secs = Int(ctx.date.timeIntervalSince(model.recordingStartedAt ?? ctx.date))
            HStack(spacing: 6) {
                Circle().fill(.red).frame(width: 9, height: 9)
                Text(String(format: "%02d:%02d", secs / 60, secs % 60))
                Text(tr("· %@×%@ · %@ fps", "\(Int(session.liveSize.width))", "\(Int(session.liveSize.height))", "\(Int(session.liveFPS.rounded()))"))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(.black.opacity(0.55)).clipShape(Capsule())
        }
    }
}

/// Information laid out like the EOS RP's own live view screen: mode, AF, battery and shots
/// left on top; shutter, aperture, exposure scale, ISO and white balance along the bottom.
/// The camera's own electronic level (live view record 0x10). Draws nothing when the camera
/// does not send it, so it never falls back to the phone's sensors.
struct CameraLevelOverlay: View {
    @ObservedObject var session: CanonEOSSession

    var body: some View {
        if let level = session.cameraLevel {
            GeometryReader { geo in
                let w = min(geo.size.width, geo.size.height) * 0.55
                let color: Color = level.isLevel ? .green : .white
                ZStack {
                    // Fixed reference ticks.
                    HStack {
                        Rectangle().frame(width: 18, height: 1)
                        Spacer()
                        Rectangle().frame(width: 18, height: 1)
                    }
                    .frame(width: w + 50)
                    .foregroundStyle(.white.opacity(0.6))
                    // Horizon line, turned by the camera's roll and shifted by its pitch.
                    Rectangle()
                        .fill(color)
                        .frame(width: w, height: 2)
                        .rotationEffect(.degrees(-level.roll))
                        .offset(y: CGFloat(max(-15, min(15, level.pitch))) * 3)
                    Text(String(format: "%.1f°", level.roll))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(color)
                        .offset(y: 18)
                }
                .shadow(color: .black.opacity(0.8), radius: 1)
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .allowsHitTesting(false)
        }
    }
}

struct CanonInfoOverlay: View {
    @ObservedObject var session: CanonEOSSession

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                badge(modeLabel)
                if let af = session.values[.focusMode] {
                    icon(af == 1 ? "arrow.triangle.2.circlepath" : "scope",
                         af == 1 ? "SERVO" : trLabel(prop: .focusMode, value: af).uppercased())
                }
                if let m = session.values[.afMethod] {
                    icon(Self.afMethodSymbol(m), Self.afMethodShort(m))
                }
                if let d = session.values[.driveMode] {
                    icon(Self.driveSymbol(d), Self.driveShort(d))
                }
                if let m = session.values[.meteringMode] {
                    Image(systemName: Self.meteringSymbol(m))
                }
                Spacer()
                Image(systemName: session.destination == .card ? "sdcard" : "iphone")
                if let shots = session.values[.availableShots] {
                    Text("[\(shots)]")
                }
                BatteryIndicator(percent: session.batteryPercent, coarse: session.batteryIsCoarse)
            }
            .padding(.horizontal, 8).padding(.top, 6)
            Spacer()
            HStack(spacing: 10) {
                value(.shutterSpeed)
                value(.aperture)
                ExposureScale(raw: session.values[.exposureCompensation])
                value(.iso)
                if let wb = session.values[.whiteBalance] {
                    Text(trLabel(prop: .whiteBalance, value: wb)).lineLimit(1)
                }
            }
            .padding(.horizontal, 8).padding(.bottom, 6)
        }
        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.9), radius: 1.5)
        .allowsHitTesting(false)
    }

    private var modeLabel: String {
        if let v = session.values[.autoExposureModeDial] {
            return trLabel(prop: .autoExposureModeDial, value: v)
        }
        if let v = session.values[.autoExposureMode] {
            return trLabel(prop: .autoExposureMode, value: v)
        }
        return "—"
    }

    /// Symbol plus a short label, like the icons on the camera's own live view screen.
    private func icon(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 2) {
            Image(systemName: symbol)
            if !text.isEmpty { Text(text).lineLimit(1) }
        }
    }

    static func afMethodSymbol(_ v: UInt32) -> String {
        switch v {
        case 2: return "person.crop.square"
        case 1: return "square"
        case 10: return "smallcircle.filled.circle"
        case 4, 7, 8, 11, 12, 13, 14: return "square.dashed"
        case 5, 6: return "plus.square"
        default: return "viewfinder"
        }
    }

    static func afMethodShort(_ v: UInt32) -> String {
        switch v {
        case 2: return tr("MẶT")
        case 1: return tr("1 ĐIỂM")
        case 10: return "SPOT"
        case 4: return tr("VÙNG")
        case 5, 6: return tr("MỞ RỘNG")
        default: return ""
        }
    }

    static func driveSymbol(_ v: UInt32) -> String {
        switch v {
        case 0x01, 0x04, 0x05, 0x12, 0x14: return "square.stack.3d.up"
        case 0x07, 0x10, 0x11: return "timer"
        case 0x06, 0x13: return "speaker.slash"
        default: return "square"
        }
    }

    static func driveShort(_ v: UInt32) -> String {
        switch v {
        case 0x04, 0x12: return "H"
        case 0x05: return "L"
        case 0x10: return "10s"
        case 0x11: return "2s"
        default: return ""
        }
    }

    static func meteringSymbol(_ v: UInt32) -> String {
        switch v {
        case 1: return "camera.metering.spot"
        case 4: return "camera.metering.partial"
        case 5: return "camera.metering.center.weighted"
        default: return "camera.metering.matrix"
        }
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(.white, lineWidth: 1))
    }

    @ViewBuilder
    private func value(_ prop: CanonProp) -> some View {
        if let v = session.values[prop] {
            Text(trLabel(prop: prop, value: v)).lineLimit(1)
        }
    }
}

/// Last transfer message or camera error, shown above the bottom info line.
private struct Toast: View {
    @EnvironmentObject var captures: CaptureCoordinator
    let session: CanonEOSSession?

    var body: some View {
        if let session {
            Inner(session: session, captures: captures)
        } else if let msg = captures.lastMessage {
            Self.bubble(msg)
        }
    }

    private struct Inner: View {
        @ObservedObject var session: CanonEOSSession
        @ObservedObject var captures: CaptureCoordinator
        var body: some View {
            if let msg = captures.lastMessage ?? session.lastError { Toast.bubble(msg) }
        }
    }

    static func bubble(_ msg: String) -> some View {
        Text(msg).font(.caption2).lineLimit(2)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.black.opacity(0.55)).clipShape(Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 30)
            .allowsHitTesting(false)
    }
}

/// Battery icon. Canon only reports four steps over USB (like the bars on the camera), so the
/// number is shown only when the camera gives a real percentage.
struct BatteryIndicator: View {
    let percent: Int?
    var coarse = false

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: symbol)
                .foregroundStyle((percent ?? 100) <= 15 ? Color.red : Color.white)
            if let percent, !coarse { Text("\(percent)%") }
        }
    }

    private var symbol: String {
        guard let p = percent else { return "battery.100" }
        switch p {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }
}

/// Canon-style exposure level scale from −3 to +3 with a marker at the compensation value.
struct ExposureScale: View {
    let raw: UInt32?

    var body: some View {
        Canvas { ctx, size in
            let mid = size.width / 2
            let unit = size.width / 6.6
            for i in -3...3 {
                let x = mid + CGFloat(i) * unit
                let h: CGFloat = i == 0 ? 7 : 4
                ctx.fill(Path(CGRect(x: x - 0.5, y: size.height - h - 4, width: 1, height: h)), with: .color(.white))
                for t in 1...2 where i < 3 {
                    let tx = x + CGFloat(t) * unit / 3
                    ctx.fill(Path(CGRect(x: tx - 0.5, y: size.height - 6, width: 1, height: 2)), with: .color(.white))
                }
            }
            let ev = raw.map { Double(Int8(bitPattern: UInt8(truncatingIfNeeded: $0))) / 8 } ?? 0
            let mx = mid + CGFloat(max(-3.3, min(3.3, ev))) * unit
            var tri = Path()
            tri.move(to: CGPoint(x: mx, y: size.height - 10))
            tri.addLine(to: CGPoint(x: mx - 3, y: size.height - 15))
            tri.addLine(to: CGPoint(x: mx + 3, y: size.height - 15))
            tri.closeSubpath()
            ctx.fill(tri, with: .color(.white))
        }
        .frame(width: 86, height: 18)
    }
}

/// The AF frame shown where the user tapped: white while focusing, green when the camera
/// accepted the focus, orange when it did not.
/// The camera's own AF frames as it reports them with each live view picture: white while
/// waiting, green while focus is held. This is where the camera really focuses (face tracking,
/// Servo, zones), so it replaces guessing from where the finger landed.
struct CameraAFOverlay: View {
    @ObservedObject var session: CanonEOSSession
    let mirrored: Bool

    var body: some View {
        GeometryReader { geo in
            if session.zoom == 1 {
                ForEach(Array(session.afFrames.enumerated()), id: \.offset) { _, f in
                    let x = mirrored ? 1 - f.rect.maxX : f.rect.minX
                    let w = max(f.rect.width * geo.size.width, 14)
                    let h = max(f.rect.height * geo.size.height, 14)
                    Rectangle()
                        .stroke(f.focused ? Color.green : Color.white.opacity(0.85), lineWidth: f.focused ? 2 : 1.5)
                        .frame(width: w, height: h)
                        .position(x: x * geo.size.width + w / 2, y: f.rect.minY * geo.size.height + h / 2)
                        .shadow(color: .black.opacity(0.6), radius: 1)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

struct FocusBox: View {
    let state: FocusMark.State
    @State private var pulse = false

    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .stroke(color, lineWidth: 2)
            .frame(width: 70, height: 70)
            .scaleEffect(state == .focusing ? (pulse ? 0.85 : 1.15) : 1)
            .animation(state == .focusing ? .easeInOut(duration: 0.35).repeatForever(autoreverses: true) : .default, value: pulse)
            .onAppear { pulse = true }
            .allowsHitTesting(false)
    }

    private var color: Color {
        switch state {
        case .focusing: return .white
        case .focused: return .green
        case .failed: return .orange
        }
    }
}

/// Horizontal dial like the iPhone Camera's exposure wheel. Drag to scroll through the values
/// the camera allows; the value under the yellow marker is sent when the finger lifts.
struct ValueDial: View {
    let values: [UInt32]
    let current: UInt32?
    let label: (UInt32) -> String
    /// Draws a value as an icon (white balance, metering, AF, drive, style). Text when nil.
    var icon: ((UInt32, Bool) -> AnyView)? = nil
    let onCommit: (UInt32) -> Void

    @State private var drag: CGFloat = 0
    @State private var pending: UInt32?
    @State private var lastHaptic = 0
    private let haptics = UISelectionFeedbackGenerator()

    /// Spacing between values, wide enough for the longest label so names such as white balance
    /// presets never overlap (about 7.5 pt per character at this font size, plus a gap).
    private var step: CGFloat {
        if icon != nil { return 64 }
        let longest = values.map { label($0).count }.max() ?? 4
        return max(66, CGFloat(longest) * 7.5 + 22)
    }

    private var baseIndex: Int {
        let target = pending ?? current
        return values.firstIndex { $0 == target } ?? 0
    }

    var body: some View {
        GeometryReader { geo in
            let mid = geo.size.width / 2
            let position = CGFloat(baseIndex) - drag / step
            let centered = Int(position.rounded())
            ZStack {
                ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                    let x = mid + (CGFloat(i) - position) * step
                    if x > -step, x < geo.size.width + step {
                        VStack(spacing: 3) {
                            if let icon {
                                icon(v, i == centered)
                                    .foregroundStyle(i == centered ? Color.yellow : Color.white.opacity(0.75))
                                    .accessibilityLabel(label(v))
                            } else {
                                Text(label(v))
                                    .font(.system(size: 13, weight: i == centered ? .bold : .regular).monospacedDigit())
                                    .foregroundStyle(i == centered ? Color.yellow : Color.white.opacity(0.8))
                                    .lineLimit(1).fixedSize()
                            }
                            Rectangle().fill(i == centered ? Color.yellow : Color.white.opacity(0.5))
                                .frame(width: 1, height: i == centered ? 12 : 7)
                        }
                        .position(x: x, y: geo.size.height / 2)
                        .onTapGesture { commit(i) }
                    }
                }
                Image(systemName: "arrowtriangle.down.fill")
                    .font(.system(size: 8)).foregroundStyle(.yellow)
                    .position(x: mid, y: 4)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { g in
                        drag = g.translation.width
                        let idx = Int((CGFloat(baseIndex) - drag / step).rounded())
                        if idx != lastHaptic { haptics.selectionChanged(); lastHaptic = idx }
                    }
                    .onEnded { g in
                        let idx = Int((CGFloat(baseIndex) - g.predictedEndTranslation.width / step).rounded())
                        drag = 0
                        commit(idx)
                    }
            )
        }
        .frame(height: icon == nil ? 46 : 58)
        .clipped()
        .onChange(of: current) { _ in pending = nil }
        .overlay {
            if values.isEmpty {
                Text(tr("Máy ảnh không cho chỉnh thông số này ở chế độ hiện tại"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func commit(_ index: Int) {
        guard !values.isEmpty else { return }
        let i = max(0, min(values.count - 1, index))
        guard values[i] != (pending ?? current) else { return }
        pending = values[i]
        onCommit(values[i])
    }
}

// MARK: - Control panel

/// Badge like Canon's "Tv" / "Av" / "ISO": white rounded box, black text.
private struct ParamBadge: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .heavy))
            .foregroundStyle(.black)
            .padding(.horizontal, 3).padding(.vertical, 0.5)
            .background(RoundedRectangle(cornerRadius: 2.5).fill(.white))
    }
}

/// First row: shooting mode (from the mode dial, read only), Tv, Av, exposure compensation, ISO.
private struct ExposureRow: View {
    @ObservedObject var session: CanonEOSSession
    @Binding var active: CanonProp?
    let vertical: Bool

    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            Text(modeLabel)
                .font(.system(size: modeLabel.count > 2 ? 22 : 44, weight: .heavy))
                .foregroundStyle(Color(white: 0.45))
                .lineLimit(1).minimumScaleFactor(0.5)
                .frame(width: vertical ? 70 : 60, height: vertical ? 70 : 44)
            cell(.shutterSpeed, badge: "Tv")
            cell(.aperture, badge: "Av")
            cell(.exposureCompensation, badge: "±")
            cell(.iso, badge: "ISO")
        }
        .padding(.horizontal, vertical ? 0 : 12)
    }

    private var modeLabel: String {
        if let v = session.values[.autoExposureModeDial] { return trLabel(prop: .autoExposureModeDial, value: v) }
        if let v = session.values[.autoExposureMode] { return trLabel(prop: .autoExposureMode, value: v) }
        return "—"
    }

    private func short(_ prop: CanonProp) -> String {
        guard let v = session.values[prop] else { return "—" }
        let l = trLabel(prop: prop, value: v)
        switch prop {
        case .aperture: return l.replacingOccurrences(of: "f/", with: "F")
        case .iso: return l.replacingOccurrences(of: "ISO ", with: "")
        case .exposureCompensation: return l.replacingOccurrences(of: " EV", with: "")
        default: return l.replacingOccurrences(of: "\"", with: "''")
        }
    }

    @ViewBuilder
    private func cell(_ prop: CanonProp, badge: String) -> some View {
        let enabled = !session.options(for: prop).isEmpty
        let isActive = active == prop
        Button {
            active = isActive ? nil : prop
        } label: {
            let content = Group {
                ParamBadge(text: badge)
                Text(short(prop))
                    .font(.system(size: 17, weight: .regular).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundStyle(isActive ? Color.yellow : Color.white)
            }
            if vertical {
                VStack(spacing: 6) { content }.frame(width: 76, height: 70)
            } else {
                HStack(spacing: 4) { content }.frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .disabled(!enabled)
        .opacity(enabled || session.values[prop] != nil ? 1 : 0.35)
        .opacity(prop == .exposureCompensation && !enabled ? 0 : 1)
    }
}

/// Second row: white balance, metering, AF operation, drive mode, Picture Style.
/// Grey when the camera does not allow changing the setting in the current mode.
private struct SettingsRow: View {
    @ObservedObject var session: CanonEOSSession
    @Binding var active: CanonProp?
    let vertical: Bool

    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            cell(.whiteBalance) { wbIcon }
            cell(.meteringMode) { Image(systemName: meteringSymbol).font(.system(size: 30, weight: .light)) }
            cell(.focusMode) { afIcon }
            cell(.afMethod) { afMethodIcon }
            cell(.driveMode) { driveIcon }
            cell(.pictureStyle) { styleIcon }
        }
        .padding(.horizontal, vertical ? 0 : 18)
    }

    @ViewBuilder
    private func cell<Content: View>(_ prop: CanonProp, @ViewBuilder _ content: () -> Content) -> some View {
        let enabled = !session.options(for: prop).isEmpty
        let isActive = active == prop
        Button {
            active = isActive ? nil : prop
        } label: {
            content()
                .foregroundStyle(isActive ? Color.yellow : (enabled ? Color.white : Color(white: 0.4)))
                .frame(maxWidth: vertical ? 76 : .infinity, minHeight: vertical ? 54 : 50)
        }
        .disabled(!enabled)
        .accessibilityLabel(session.label(prop))
    }

    private var wbIcon: some View {
        let v = session.values[.whiteBalance] ?? 0
        let text: String
        switch v {
        case 0: text = "AWB"
        case 23: text = "AWBw"
        case 1: text = "☀︎"
        case 2: text = "☁︎"
        case 8: text = tr("Râm")
        case 3: text = "W"
        case 4: text = "FL"
        case 5: text = "⚡︎"
        case 6: text = "C"
        case 9: text = session.values[.colorTemperature].map { "\($0)K" } ?? "K"
        default: text = "WB"
        }
        return Text(text)
            .font(.system(size: 17, weight: .heavy))
            .padding(.horizontal, 4).padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(lineWidth: 2))
    }

    private var meteringSymbol: String {
        switch session.values[.meteringMode] {
        case 1?: return "camera.metering.spot"
        case 4?: return "camera.metering.partial"
        case 5?: return "camera.metering.center.weighted"
        default: return "camera.metering.matrix"
        }
    }

    private var afIcon: some View {
        let v = session.values[.focusMode]
        let text: String
        switch v {
        case 0?: text = "ONE SHOT"
        case 1?: text = "SERVO"
        case 2?: text = "AI FOCUS"
        case 3?: text = "MF"
        default: text = "AF"
        }
        return VStack(spacing: 0) {
            Text(v == 3 ? "MF" : "AF").font(.system(size: 17, weight: .heavy))
            if v != 3 { Text(text).font(.system(size: 8, weight: .bold)) }
        }
    }

    /// AF method (face + tracking, zone, 1-point, ...), drawn as a small frame icon with a caption.
    private var afMethodIcon: some View {
        let v = session.values[.afMethod]
        let symbol: String
        let caption: String
        switch v {
        case 2?: symbol = "person.crop.square"; caption = tr("MẶT")
        case 4?, 7?, 8?, 11?, 12?, 13?: symbol = "square.grid.3x3.square"; caption = tr("VÙNG")
        case 1?: symbol = "plus.viewfinder"; caption = tr("1 ĐIỂM")
        case 5?, 6?: symbol = "square.grid.3x3.middle.filled"; caption = tr("MỞ RỘNG")
        case 10?: symbol = "smallcircle.filled.circle"; caption = "SPOT"
        case 14?: symbol = "rectangle.dashed"; caption = tr("TOÀN")
        default: symbol = "viewfinder"; caption = tr("KIỂU AF")
        }
        return VStack(spacing: 1) {
            Image(systemName: symbol).font(.system(size: 24, weight: .regular))
            Text(caption).font(.system(size: 8, weight: .bold)).lineLimit(1)
        }
    }

    private var driveIcon: some View {
        let v = session.values[.driveMode] ?? 0
        let symbol: String
        let suffix: String
        switch v {
        case 0x00, 0x06, 0x13: symbol = "square"; suffix = ""
        case 0x04, 0x12: symbol = "square.stack.3d.down.right"; suffix = "H"
        case 0x05: symbol = "square.stack.3d.down.right"; suffix = "L"
        case 0x10: symbol = "timer"; suffix = "10"
        case 0x11: symbol = "timer"; suffix = "2"
        default: symbol = "square.stack.3d.down.right"; suffix = ""
        }
        return HStack(alignment: .top, spacing: 1) {
            Image(systemName: symbol).font(.system(size: 26, weight: .regular))
            Text(suffix).font(.system(size: 14, weight: .heavy))
        }
    }

    private var styleIcon: some View {
        let label = session.values[.pictureStyle].map { trLabel(prop: .pictureStyle, value: $0) }
        return VStack(spacing: 1) {
            Image(systemName: "circle.lefthalf.filled").font(.system(size: 26, weight: .semibold))
            if let label { Text(label).font(.system(size: 8, weight: .bold)).lineLimit(1) }
        }
    }
}

/// White "AF" disc: half press to focus at the last AF point (or the middle).
private struct AFButton: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Button { Task { await model.autofocusNow() } } label: {
            Text("AF").font(.system(size: 22, weight: .heavy))
                .foregroundStyle(.black)
                .frame(width: 52, height: 52)
                .background(Circle().fill(.white))
        }
        .disabled(model.session == nil)
        .opacity(model.session == nil ? 0.4 : 1)
        .accessibilityLabel(tr("Lấy nét"))
    }
}

/// Canon-style shutter: white disc inside a white ring. Red dot in video mode.
/// In photo mode the press is held on the camera while the finger stays down, so a continuous
/// drive mode shoots a burst, exactly like holding the camera's own shutter button.
private struct ShutterButton: View {
    @EnvironmentObject var model: AppModel
    @State private var down = false

    var body: some View {
        face
            .scaleEffect(down || model.shutterHeld ? 0.92 : 1)
            .opacity(model.session == nil ? 0.4 : 1)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !down, model.session != nil else { return }
                        down = true
                        if model.captureMode == .photo { model.shutterDown() }
                    }
                    .onEnded { _ in
                        guard down else { return }
                        down = false
                        if model.captureMode == .photo {
                            model.shutterUp()
                        } else {
                            Task { await model.shutter() }
                        }
                    }
            )
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(model.captureMode == .photo ? tr("Chụp, giữ để chụp liên tiếp") : (model.isRecording ? tr("Dừng quay") : "Quay"))
            .accessibilityAction {
                if model.captureMode == .photo {
                    model.shutterDown()
                    model.shutterUp()
                } else {
                    Task { await model.shutter() }
                }
            }
    }

    private var face: some View {
        ZStack {
            Circle().strokeBorder(model.shutterHeld ? Color.red : Color.white, lineWidth: 5).frame(width: 84, height: 84)
            Circle().fill(.white).frame(width: 66, height: 66)
            if model.captureMode == .video {
                RoundedRectangle(cornerRadius: model.isRecording ? 5 : 15)
                    .fill(.red)
                    .frame(width: 30, height: 30)
                    .animation(.easeInOut(duration: 0.2), value: model.isRecording)
            }
        }
    }
}


/// Switch between photo and video like Canon's slider with camera and movie icons.
private struct PhotoVideoSwitch: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                model.captureMode = model.captureMode == .photo ? .video : .photo
            }
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: model.captureMode == .photo ? .leading : .trailing) {
                    Capsule().fill(Color(white: 0.35)).frame(width: 54, height: 22)
                    Circle().fill(.white).frame(width: 20, height: 20).padding(.horizontal, 1)
                }
                HStack(spacing: 10) {
                    Image(systemName: "camera.fill")
                        .foregroundStyle(model.captureMode == .photo ? Color.white : Color(white: 0.5))
                    Image(systemName: "video.fill")
                        .foregroundStyle(model.captureMode == .video ? Color.white : Color(white: 0.5))
                }
                .font(.system(size: 17))
            }
        }
        .disabled(model.isRecording)
        .accessibilityLabel(model.captureMode == .photo ? tr("Đang ở chế độ ảnh") : tr("Đang ở chế độ video"))
    }
}

private struct LastCaptureButton: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var captures: CaptureCoordinator
    @State private var image: UIImage?

    private var latest: CapturedItem? { captures.items.first { $0.kind != .raw && $0.kind != .video } }

    var body: some View {
        Button {
            model.selectedTab = .gallery
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.15))
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo.on.rectangle.angled").font(.system(size: 26)).foregroundStyle(.white)
                }
            }
            .frame(width: 62, height: 62)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(white: 0.45), lineWidth: 2))
        }
        .task(id: latest?.id) {
            if let latest { image = await Thumbnail.image(for: latest, maxPixel: 300) } else { image = nil }
        }
        .accessibilityLabel(tr("Ảnh vừa chụp"))
    }
}

// MARK: - Settings sheet

struct CaptureSettingsSheet: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var looks: LookStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(tr("Lưới bố cục"), selection: $model.grid) {
                        ForEach(GridStyle.allCases) { Text(tr($0.rawValue)).tag($0) }
                    }
                    Picker(tr("Live view hiện trên"), selection: $model.liveOutput) {
                        Text(tr("Điện thoại")).tag(CanonEVFOutput.host)
                        Text(tr("Máy ảnh")).tag(CanonEVFOutput.camera)
                        Text(tr("Cả hai")).tag(CanonEVFOutput.both)
                    }
                    Toggle(tr("Thông số trên live view"), isOn: $model.showInfoOverlay)
                    Toggle(tr("Thước cân bằng của máy ảnh"), isOn: $model.showCameraLevel)
                    Toggle(tr("Wi-Fi: ưu tiên tốc độ live view"), isOn: $model.preferFrameRate)
                } header: {
                    Text(tr("Hiển thị"))
                } footer: {
                    Text(tr("Thước cân bằng lấy từ cảm biến của máy ảnh, chỉ hiện khi máy ảnh gửi dữ liệu này kèm live view. Ưu tiên tốc độ: khi nối Wi-Fi, app hỏi thông số máy ảnh thưa hơn (khoảng mỗi giây) và giải mã hình nhỏ hơn để có nhiều khung hình mỗi giây hơn. Máy ảnh không cho chọn chất lượng hình live view nên dung lượng mỗi khung vẫn như cũ."))
                }
                Section {
                    Toggle(tr("Xem trước style trên live view"), isOn: $model.previewLook)
                    LabeledContent(tr("Style đang chọn"), value: tr(looks.selection.name))
                } footer: {
                    Text(tr("Đổi style ở tab Style."))
                }
                Section(tr("Chạm vào live view")) {
                    Picker(tr("Khi chạm"), selection: $model.tapAction) {
                        ForEach(TapAction.allCases) { Text(tr($0.rawValue)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                if let s = model.session {
                    DestinationSection(session: s)
                    LiveInfoSection(session: s)
                }
                Section {
                    NavigationLink(tr("Nhật ký chẩn đoán")) { DiagnosticsView() }
                } footer: {
                    Text(tr("Chọn Cả hai để vẫn dùng nút và vòng xoay trên máy ảnh trong khi xem live view trên điện thoại; thay đổi trên máy ảnh sẽ hiện lại trong app."))
                }
            }
            .navigationTitle(tr("Cài đặt chụp"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(tr("Xong")) { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct DestinationSection: View {
    @ObservedObject var session: CanonEOSSession
    var body: some View {
        Section {
            Picker(tr("Lưu ảnh vào"), selection: Binding(
                get: { session.destination },
                set: { d in Task { await session.setDestination(d) } })) {
                Text(tr("Thẻ nhớ")).tag(CanonCaptureDestination.card)
                Text(tr("Điện thoại")).tag(CanonCaptureDestination.host)
                Text(tr("Cả hai (thử)")).tag(CanonCaptureDestination.both)
            }
        } footer: {
            Text(tr("Chọn Điện thoại để chụp không cần thẻ. Trên máy ảnh cần bật Nhả màn trập không cần thẻ."))
        }
    }
}

private struct LiveInfoSection: View {
    @ObservedObject var session: CanonEOSSession
    var body: some View {
        Section {
            LabeledContent("Live view", value: session.liveSize == .zero ? tr("Chưa bật") :
                tr("%@×%@, %@ hình/giây", "\(Int(session.liveSize.width))", "\(Int(session.liveSize.height))", "\(Int(session.liveFPS.rounded()))"))
        } footer: {
            Text(tr("Video quay trên điện thoại lấy từ luồng live view này, nên có cùng độ phân giải và số hình mỗi giây. Muốn Full HD hoặc 4K thì máy ảnh phải tự quay vào thẻ."))
        }
    }
}


/// Icon for one value of a camera setting, as on Canon's own screens: used by the setting dial so
/// the choices read at a glance instead of as long names. The full name stays for VoiceOver.
struct SettingIcon: View {
    let prop: CanonProp
    let value: UInt32
    var highlighted = false

    static func has(_ prop: CanonProp) -> Bool {
        [.whiteBalance, .meteringMode, .focusMode, .afMethod, .driveMode, .pictureStyle].contains(prop)
    }

    var body: some View {
        VStack(spacing: 1) {
            main.frame(height: 26)
            Text(caption).font(.system(size: 8, weight: .bold)).lineLimit(1).fixedSize()
        }
    }

    @ViewBuilder
    private var main: some View {
        switch prop {
        case .whiteBalance:
            Text(wbText)
                .font(.system(size: 14, weight: .heavy))
                .padding(.horizontal, 3)
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(lineWidth: 1.5))
        case .meteringMode:
            Image(systemName: CanonInfoOverlay.meteringSymbol(value)).font(.system(size: 22))
        case .focusMode:
            Text(value == 3 ? "MF" : "AF").font(.system(size: 17, weight: .heavy))
        case .afMethod:
            Image(systemName: afSymbol).font(.system(size: 22))
        case .driveMode:
            Image(systemName: CanonInfoOverlay.driveSymbol(value)).font(.system(size: 22))
        case .pictureStyle:
            Text(styleCode)
                .font(.system(size: 13, weight: .heavy))
                .frame(minWidth: 26, minHeight: 22)
                .overlay(Circle().stroke(lineWidth: 1.5))
        default:
            Text(trLabel(prop: prop, value: value)).font(.system(size: 12))
        }
    }

    private var caption: String {
        switch prop {
        case .whiteBalance: return ""
        case .meteringMode:
            switch value { case 1: return tr("ĐIỂM"); case 4: return tr("MỘT PHẦN"); case 5: return tr("TRUNG TÂM"); default: return tr("ĐÁNH GIÁ") }
        case .focusMode:
            switch value { case 0: return "ONE SHOT"; case 1: return "SERVO"; case 2: return "AI FOCUS"; default: return "" }
        case .afMethod:
            switch value {
            case 2: return tr("MẶT")
            case 1: return tr("1 ĐIỂM")
            case 10: return "SPOT"
            case 5, 6: return tr("MỞ RỘNG")
            case 14: return tr("TOÀN")
            case 4, 7, 8, 11, 12, 13: return tr("VÙNG")
            default: return ""
            }
        case .driveMode:
            switch value {
            case 0x04, 0x12: return "CAO"
            case 0x05: return tr("THẤP")
            case 0x01, 0x14: return tr("LIÊN TIẾP")
            case 0x10: return tr("10 GIÂY")
            case 0x11: return tr("2 GIÂY")
            case 0x07: return tr("HẸN GIỜ")
            case 0x06, 0x13: return tr("IM LẶNG")
            default: return tr("ĐƠN")
            }
        case .pictureStyle: return ""
        default: return ""
        }
    }

    private var afSymbol: String {
        switch value {
        case 2: return "person.crop.square"
        case 4, 7, 8, 11, 12, 13: return "square.grid.3x3.square"
        case 1: return "plus.viewfinder"
        case 5, 6: return "square.grid.3x3.middle.filled"
        case 10: return "smallcircle.filled.circle"
        case 14: return "rectangle.dashed"
        default: return "viewfinder"
        }
    }

    private var wbText: String {
        switch value {
        case 0: return "AWB"
        case 23: return "AWBw"
        case 1: return "☀︎"
        case 2: return "☁︎"
        case 8: return tr("Râm")
        case 3: return "W"
        case 4: return "FL"
        case 5: return "⚡︎"
        case 6: return "C"
        case 9: return "K"
        default: return "WB"
        }
    }

    /// Canon's own two-letter codes for Picture Styles.
    private var styleCode: String {
        switch value {
        case 0x87: return "A"
        case 0x81: return "S"
        case 0x82: return "P"
        case 0x83: return "L"
        case 0x88: return "FD"
        case 0x84: return "N"
        case 0x85: return "F"
        case 0x86: return "M"
        case 0x21: return "1"
        case 0x22: return "2"
        case 0x23: return "3"
        default: return "?"
        }
    }
}


extension View {
    /// Camera-only controls: dimmed and not tappable until a camera is connected.
    func needsCamera(_ connected: Bool) -> some View {
        disabled(!connected)
            .opacity(connected ? 1 : 0.3)
            .animation(.easeInOut(duration: 0.2), value: connected)
    }
}
