import SwiftUI
import UIKit
import EOSCore

/// Shooting screen modeled on the iPhone Camera app: live view on top, a strip of exposure
/// chips with a value dial, a PHOTO / VIDEO switch and a big shutter. In landscape the live view
/// takes the whole height and the controls move to the sides.
struct CaptureView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var looks: LookStore
    @EnvironmentObject var captures: CaptureCoordinator
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var activeParam: CanonProp?

    private var isLandscape: Bool { verticalSizeClass == .compact }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if isLandscape { landscape } else { portrait }
        }
        .toolbar(isLandscape ? .hidden : .visible, for: .tabBar)
        .statusBarHidden(isLandscape)
    }

    // MARK: Layouts

    private var portrait: some View {
        VStack(spacing: 8) {
            TopBar(axis: .horizontal)
            LiveViewPane()
            Spacer(minLength: 0)
            if let session = model.session {
                if let prop = activeParam {
                    dial(session, prop)
                }
                ParameterStrip(session: session, active: $activeParam)
            } else {
                notConnected
            }
            ModeSwitcher()
            HStack {
                LastCaptureButton()
                Spacer()
                ShutterButton()
                Spacer()
                LiveViewToggle()
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 6)
        }
    }

    private var landscape: some View {
        HStack(spacing: 0) {
            TopBar(axis: .vertical)
                .frame(width: 52)
            ZStack(alignment: .bottom) {
                LiveViewPane()
                if let session = model.session {
                    VStack(spacing: 4) {
                        if let prop = activeParam { dial(session, prop) }
                        ParameterStrip(session: session, active: $activeParam)
                    }
                    .padding(.vertical, 6)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(spacing: 18) {
                LastCaptureButton()
                Spacer()
                ShutterButton()
                ModeSwitcher(vertical: true)
                Spacer()
                LiveViewToggle()
            }
            .frame(width: 92)
            .padding(.vertical, 10)
        }
        .ignoresSafeArea(.container, edges: .vertical)
    }

    private var notConnected: some View {
        Button {
            model.selectedTab = .connect
        } label: {
            Label("Chưa nối máy ảnh. Mở tab Kết nối", systemImage: "cable.connector")
                .font(.footnote)
        }
        .padding(.vertical, 8)
    }

    private func dial(_ session: CanonEOSSession, _ prop: CanonProp) -> some View {
        ValueDial(values: session.allowed[prop] ?? [], current: session.values[prop],
                  label: { CanonValues.label(prop: prop, value: $0) }) { v in
            Task { await session.set(prop, v) }
        }
        .id(prop)
    }
}

// MARK: - Live view with Canon-style information

struct LiveViewPane: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var captures: CaptureCoordinator

    var body: some View {
        GeometryReader { geo in
            let aspect = model.liveImage.map { CGFloat($0.width) / CGFloat(max($0.height, 1)) } ?? 1.5
            let rect = Self.fit(aspect: aspect, in: geo.size)
            ZStack {
                Color.black
                if let img = model.liveImage {
                    Image(decorative: img, scale: 1).resizable()
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "camera.viewfinder").font(.largeTitle)
                        Text(model.session == nil ? "Chưa kết nối" : "Live view đang tắt").font(.caption)
                    }
                    .foregroundStyle(.secondary)
                }
                GridOverlay(style: model.grid)
                if let session = model.session {
                    CanonInfoOverlay(session: session)
                }
                if let mark = model.focusMark {
                    FocusBox(state: mark.state)
                        .position(x: mark.point.x * rect.width, y: mark.point.y * rect.height)
                        .id(mark.id)
                }
                if model.isRecording {
                    Label("REC", systemImage: "record.circle")
                        .font(.caption.bold()).foregroundStyle(.red)
                        .padding(6).background(.black.opacity(0.5)).clipShape(Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, 28)
                }
                Toast(session: model.session)
            }
            .frame(width: rect.width, height: rect.height)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { p in
                guard model.liveImage != nil else { return }
                let n = CGPoint(x: p.x / rect.width, y: p.y / rect.height)
                Task { await model.handleTap(at: n) }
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

/// Information laid out like the EOS RP's own live view screen: mode, AF, battery and shots
/// left on top; shutter, aperture, exposure scale, ISO and white balance along the bottom.
struct CanonInfoOverlay: View {
    @ObservedObject var session: CanonEOSSession

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                badge(modeLabel)
                if let af = session.values[.focusMode] {
                    Text(CanonValues.label(prop: .focusMode, value: af))
                }
                if let m = session.values[.meteringMode] {
                    Text(CanonValues.label(prop: .meteringMode, value: m))
                }
                Spacer()
                Image(systemName: session.destination == .card ? "sdcard" : "iphone")
                if let shots = session.values[.availableShots] {
                    Text("[\(shots)]")
                }
                BatteryIndicator(percent: session.batteryPercent)
            }
            .padding(.horizontal, 8).padding(.top, 6)
            Spacer()
            HStack(spacing: 10) {
                value(.shutterSpeed)
                value(.aperture)
                ExposureScale(raw: session.values[.exposureCompensation])
                value(.iso)
                if let wb = session.values[.whiteBalance] {
                    Text(CanonValues.label(prop: .whiteBalance, value: wb)).lineLimit(1)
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
            return CanonValues.label(prop: .autoExposureModeDial, value: v)
        }
        if let v = session.values[.autoExposureMode] {
            return CanonValues.label(prop: .autoExposureMode, value: v)
        }
        return "—"
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(.white, lineWidth: 1))
    }

    @ViewBuilder
    private func value(_ prop: CanonProp) -> some View {
        if let v = session.values[prop] {
            Text(CanonValues.label(prop: prop, value: v)).lineLimit(1)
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

struct BatteryIndicator: View {
    let percent: Int?

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: symbol)
                .foregroundStyle((percent ?? 100) <= 15 ? Color.red : Color.white)
            if let percent { Text("\(percent)%") }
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

// MARK: - Controls

private struct TopBar: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var looks: LookStore
    @EnvironmentObject var captures: CaptureCoordinator
    let axis: Axis

    var body: some View {
        let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 18))
        layout {
            Circle().fill(model.session == nil ? Color.red : Color.green).frame(width: 8, height: 8)
            if axis == .horizontal {
                Text(model.status).font(.caption2).lineLimit(1).foregroundStyle(.secondary)
                Spacer(minLength: 4)
            }
            if captures.pending > 0 {
                Label("\(captures.pending)", systemImage: "arrow.down.circle").font(.caption)
                    .labelStyle(.titleAndIcon)
            }
            Menu {
                Picker("Lưới", selection: $model.grid) {
                    ForEach(GridStyle.allCases) { Text($0.rawValue).tag($0) }
                }
            } label: {
                Image(systemName: model.grid == .none ? "grid" : "grid.circle.fill")
            }
            Menu {
                Picker("Chạm", selection: $model.tapAction) {
                    ForEach(TapAction.allCases) { Text($0.rawValue).tag($0) }
                }
            } label: {
                Image(systemName: model.tapAction == .shoot ? "hand.tap.fill" : "scope")
            }
            Button {
                model.previewLook.toggle()
            } label: {
                Image(systemName: model.previewLook && !looks.selection.isNeutral ? "camera.filters" : "circle.slash")
                    .foregroundStyle(model.previewLook && !looks.selection.isNeutral ? Color.yellow : Color.white)
            }
            .accessibilityLabel("Xem trước style")
            if let session = model.session {
                DestinationMenu(session: session)
            }
            if axis == .vertical { Spacer() }
        }
        .font(.body)
        .foregroundStyle(.white)
        .padding(.horizontal, axis == .horizontal ? 12 : 0)
        .padding(.vertical, axis == .vertical ? 14 : 4)
    }
}

private struct DestinationMenu: View {
    @ObservedObject var session: CanonEOSSession

    var body: some View {
        Menu {
            Picker("Lưu ảnh", selection: Binding(
                get: { session.destination },
                set: { d in Task { await session.setDestination(d) } })) {
                Label("Thẻ nhớ", systemImage: "sdcard").tag(CanonCaptureDestination.card)
                Label("Điện thoại", systemImage: "iphone").tag(CanonCaptureDestination.host)
                Label("Cả hai (thử)", systemImage: "square.on.square").tag(CanonCaptureDestination.both)
            }
        } label: {
            Image(systemName: session.destination == .card ? "sdcard" : "iphone")
        }
    }
}

/// The row of exposure chips. Tap one to open the dial for it; values the camera does not
/// allow in the current mode (for example shutter in Av) are greyed out.
private struct ParameterStrip: View {
    @ObservedObject var session: CanonEOSSession
    @Binding var active: CanonProp?

    private let items: [(CanonProp, String)] = [
        (.shutterSpeed, "TỐC"), (.aperture, "KHẨU"), (.iso, "ISO"),
        (.exposureCompensation, "±EV"), (.whiteBalance, "WB"),
    ]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(items, id: \.0) { prop, title in
                let enabled = !(session.allowed[prop] ?? []).isEmpty
                Button {
                    active = active == prop ? nil : prop
                } label: {
                    VStack(spacing: 1) {
                        Text(title).font(.system(size: 9, weight: .bold))
                            .foregroundStyle(active == prop ? Color.black : Color.secondary)
                        Text(session.label(prop))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .foregroundStyle(active == prop ? Color.black : Color.white)
                    .background(Capsule().fill(active == prop ? Color.yellow : Color.white.opacity(0.12)))
                }
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.4)
            }
        }
        .padding(.horizontal, 10)
    }
}

/// Horizontal dial like the iPhone Camera's exposure wheel. Drag to scroll through the values
/// the camera allows; the value under the yellow marker is sent when the finger lifts.
struct ValueDial: View {
    let values: [UInt32]
    let current: UInt32?
    let label: (UInt32) -> String
    let onCommit: (UInt32) -> Void

    @State private var drag: CGFloat = 0
    @State private var pending: UInt32?
    @State private var lastHaptic = 0
    private let step: CGFloat = 66
    private let haptics = UISelectionFeedbackGenerator()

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
                            Text(label(v))
                                .font(.system(size: 13, weight: i == centered ? .bold : .regular).monospacedDigit())
                                .foregroundStyle(i == centered ? Color.yellow : Color.white.opacity(0.8))
                                .lineLimit(1).fixedSize()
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
        .frame(height: 46)
        .clipped()
        .onChange(of: current) { _ in pending = nil }
        .overlay {
            if values.isEmpty {
                Text("Máy ảnh không cho chỉnh thông số này ở chế độ hiện tại")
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

private struct ModeSwitcher: View {
    @EnvironmentObject var model: AppModel
    var vertical = false

    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 22))
        layout {
            ForEach(CaptureMode.allCases) { mode in
                Button(mode.rawValue) { model.captureMode = mode }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(model.captureMode == mode ? Color.yellow : Color.white)
                    .disabled(model.isRecording)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct ShutterButton: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Button {
            Task { await model.shutter() }
        } label: {
            ZStack {
                Circle().strokeBorder(.white, lineWidth: 4).frame(width: 74, height: 74)
                if model.captureMode == .photo {
                    Circle().fill(.white).frame(width: 60, height: 60)
                } else {
                    RoundedRectangle(cornerRadius: model.isRecording ? 6 : 30)
                        .fill(.red)
                        .frame(width: model.isRecording ? 30 : 60, height: model.isRecording ? 30 : 60)
                        .animation(.easeInOut(duration: 0.2), value: model.isRecording)
                }
            }
        }
        .buttonStyle(ShutterPressStyle())
        .disabled(model.session == nil)
        .accessibilityLabel(model.captureMode == .photo ? "Chụp" : (model.isRecording ? "Dừng quay" : "Quay"))
    }
}

private struct ShutterPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.92 : 1)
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
                RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.1))
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.6), lineWidth: 1))
        }
        .task(id: latest?.url) {
            if let url = latest?.url { image = await Thumbnail.loadThumb(url) } else { image = nil }
        }
    }
}

private struct LiveViewToggle: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let session = model.session {
            Inner(session: session)
        } else {
            Image(systemName: "eye.slash").font(.title3).frame(width: 48, height: 48)
                .background(Circle().fill(Color.white.opacity(0.12))).foregroundStyle(.gray)
        }
    }

    private struct Inner: View {
        @EnvironmentObject var model: AppModel
        @ObservedObject var session: CanonEOSSession

        var body: some View {
        Button {
            let s = session
            Task {
                if s.isLiveViewOn { await s.stopLiveView() } else { await s.startLiveView() }
            }
        } label: {
            Image(systemName: session.isLiveViewOn ? "eye.fill" : "eye.slash")
                .font(.title3)
                .frame(width: 48, height: 48)
                .background(Circle().fill(Color.white.opacity(0.12)))
        }
        .foregroundStyle(.white)
        .disabled(model.isRecording)
        .accessibilityLabel("Bật tắt live view")
        }
    }
}
