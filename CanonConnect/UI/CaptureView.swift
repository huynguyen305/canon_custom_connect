import SwiftUI
import UIKit
import EOSCore

/// Shooting screen. The picture stays clean; each setting shows once, large, under it.
/// Two layouts share the same live view and settings: full controls, and the one-hand pad where
/// the lower half of the screen is the shutter. The app reopens in the one used last.
struct CaptureView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var isLandscape: Bool { verticalSizeClass == .compact }

    var body: some View {
        ZStack {
            Palette.ground.ignoresSafeArea()
            if let s = model.session {
                ShootDeck(session: s, isLandscape: isLandscape).id(ObjectIdentifier(s))
            } else {
                VStack(spacing: 0) {
                    ShootHeader(session: nil)
                    ConnectPanel()
                }
            }
        }
        .foregroundStyle(Palette.text)
        .toolbar(isLandscape && model.session != nil ? .hidden : .visible, for: .tabBar)
        .statusBarHidden(isLandscape)
        .onAppear { startLiveViewIfNeeded() }
        .onChange(of: model.session?.transport.displayName) { _ in startLiveViewIfNeeded() }
        .onDisappear {
            if let s = model.session, !model.isRecording {
                Task { await s.stopLiveView() }
            }
        }
    }

    /// Opens straight into live view when a camera is connected, on the screen the user picked
    /// (phone, camera, or both).
    private func startLiveViewIfNeeded() {
        guard let s = model.session, !s.isLiveViewOn else { return }
        let output = model.liveOutput
        Task { await s.setLiveOutput(output) }
    }
}

// MARK: - Header

/// Camera name and state on the left (opens the connection page), view buttons on the right.
private struct ShootHeader: View {
    @EnvironmentObject var model: AppModel
    let session: CanonEOSSession?
    @AppStorage("shoot.pad") private var pad = false
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        HStack(spacing: 0) {
            Button { model.settings = .connection } label: {
                if let session { CameraState(session: session) } else {
                    HStack(spacing: 8) {
                        Circle().fill(Palette.dim).frame(width: 9, height: 9)
                        Text(tr("Chưa có máy ảnh")).font(.body.weight(.semibold))
                    }
                }
            }
            .buttonStyle(.plain)
            .frame(minHeight: 44)
            Spacer(minLength: 8)
            if session != nil {
                icon("hand.tap", on: pad, label: tr("Vùng chụp một tay")) { pad.toggle() }
                icon("grid", on: model.grid != .none, label: tr("Lưới bố cục")) { model.toggleGrid() }
            }
            icon("slider.horizontal.3", on: false, label: tr("Cài đặt")) { model.settings = .main }
        }
        .padding(.leading, 16).padding(.trailing, 8)
        .frame(height: 48)
    }

    private func icon(_ name: String, on: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 20))
                .foregroundStyle(on ? theme.accent : Palette.text)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private struct CameraState: View {
        @ObservedObject var session: CanonEOSSession
        var body: some View {
            HStack(spacing: 8) {
                Circle().fill(Palette.focus).frame(width: 9, height: 9)
                Text(session.transport.displayName.replacingOccurrences(of: "Canon ", with: ""))
                    .font(.body.weight(.semibold)).lineLimit(1)
                BatteryIndicator(percent: session.batteryPercent, coarse: session.batteryIsCoarse)
                    .font(.footnote)
                if let shots = session.values[.availableShots] {
                    Text(tr("còn %@", "\(shots)")).font(.footnote).foregroundStyle(Palette.dim).lineLimit(1)
                }
            }
        }
    }
}

// MARK: - No camera

private struct ConnectPanel: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("Kết nối máy ảnh")).font(.title.bold())
                Text(model.reconnecting ? tr("Máy ảnh đã tắt hoặc mất Wi-Fi.\nĐang chờ máy bật lại để nối tiếp…") : model.status)
                    .font(.subheadline).foregroundStyle(Palette.dim)
                    .padding(.bottom, 6)
                if model.reconnecting {
                    HStack {
                        ProgressView().tint(theme.accent)
                        Spacer()
                        Button(tr("Dừng")) { model.stopReconnecting() }.foregroundStyle(theme.accent)
                    }
                }
                option(tr("Cáp USB-C"), tr("Nhanh nhất. Cắm cáp và bật máy ảnh, app tự nối."), filled: true) { model.connectUSB() }
                option("Wi-Fi", tr("Trên máy ảnh: Wi-Fi function, Remote control (EOS Utility), Easy connection."), filled: false) {
                    model.settings = .connection
                }
                Button(tr("Xem ảnh không cần máy ảnh")) { model.selectedTab = .library }
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(Palette.text)
                    .padding(.top, 12)
            }
            .padding(20)
        }
    }

    private func option(_ title: String, _ text: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title3.bold())
                Text(text).font(.subheadline).multilineTextAlignment(.leading)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(filled ? Palette.ink : Palette.text)
            .background(filled ? theme.accent : Palette.panel, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Deck

/// What the strip under the values shows.
private enum DeckStrip: Equatable {
    case dial(CanonProp)
    case looks
}

private struct ShootDeck: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var session: CanonEOSSession
    let isLandscape: Bool
    @AppStorage("shoot.pad") private var pad = false
    @State private var strip: DeckStrip = .dial(.shutterSpeed)
    @State private var cameraSheet = false
    @ObservedObject private var theme = Theme.shared

    static let exposure: [CanonProp] = [.shutterSpeed, .aperture, .iso, .exposureCompensation]

    var body: some View {
        Group {
            if isLandscape { landscape } else { portrait }
        }
        .sheet(isPresented: $cameraSheet) { CameraSheet(session: session) }
        .onAppear { chooseFirstStrip() }
        .onChange(of: session.allowed.count) { _ in chooseFirstStrip() }
    }

    /// Starts on a setting the camera lets the app change in the current mode.
    private func chooseFirstStrip() {
        guard case let .dial(p) = strip, session.options(for: p).isEmpty,
              let first = Self.exposure.first(where: { !session.options(for: $0).isEmpty }) else { return }
        strip = .dial(first)
    }

    private var portrait: some View {
        VStack(spacing: 0) {
            ShootHeader(session: session)
            LiveViewPane().aspectRatio(3.0 / 2.0, contentMode: .fit)
            if pad {
                ShootPad(session: session)
            } else {
                GeometryReader { geo in controls(compact: geo.size.height < 350) }
            }
        }
    }

    private func controls(compact: Bool) -> some View {
        VStack(spacing: 0) {
            if !compact { MeterRow(session: session).frame(height: 42) }
            HStack(spacing: 6) {
                ForEach(Self.exposure, id: \.self) { readout($0) }
            }
            .padding(.horizontal, 12).padding(.top, compact ? 8 : 0)
            stripView.frame(height: 74).padding(.top, 6)
            SetupStrip(session: session)
            Spacer(minLength: 4)
            shutterRow
            Spacer(minLength: 4)
        }
    }

    private func readout(_ p: CanonProp) -> some View {
        let enabled = !session.options(for: p).isEmpty
        let on = strip == .dial(p)
        return Button { strip = .dial(p) } label: {
            VStack(spacing: 1) {
                Text(propName(p)).font(.caption.weight(.medium)).opacity(0.85).lineLimit(1).minimumScaleFactor(0.7)
                Text(shortValue(p, session.values[p]))
                    .font(.system(size: 25, weight: .semibold).width(.condensed).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.5)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 66)
            .foregroundStyle(on && enabled ? Palette.ink : Palette.text)
            .background(on && enabled ? theme.accent : Palette.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                // The camera just changed this one.
                if changedOnCamera == p { RoundedRectangle(cornerRadius: 12).stroke(Palette.text, lineWidth: 2.5) }
            }
            .opacity(enabled ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel("\(propName(p)) \(shortValue(p, session.values[p]))")
    }

    private var changedOnCamera: CanonProp? { model.notice == nil ? nil : session.cameraChange?.prop }

    @ViewBuilder
    private var stripView: some View {
        switch strip {
        case let .dial(p):
            ValueDial(values: session.options(for: p), current: session.values[p], label: { shortValue(p, $0) }) { v in
                Task { await session.set(p, v) }
            }
            .id(p)
        case .looks:
            LookStrip()
        }
    }

    private var shutterRow: some View {
        HStack {
            LastCaptureButton()
            Spacer()
            looksButton
            Spacer()
            ShutterButton()
            Spacer()
            AFButton()
            Spacer()
            cameraButton
        }
        .padding(.horizontal, 18)
    }

    private var looksButton: some View {
        let on = strip == .looks
        return Button { strip = on ? .dial(.shutterSpeed) : .looks; if on { chooseFirstStrip() } } label: {
            Image(systemName: "camera.filters").font(.system(size: 21))
                .frame(width: 52, height: 52)
                .foregroundStyle(on ? Palette.ink : Palette.text)
                .background(on ? theme.accent : Palette.panel, in: Circle())
        }
        .accessibilityLabel(tr("Style trên live view"))
    }

    /// Shows the focus mode, focus area and shutter mode; opens every other camera setting.
    private var cameraButton: some View {
        Button { cameraSheet = true } label: {
            VStack(spacing: 1) {
                ForEach([CanonProp.focusMode, .afMethod, .driveMode], id: \.self) { p in
                    Text(shortValue(p, session.values[p])).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 4)
            .frame(width: 62, height: 62)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("Thiết lập máy ảnh"))
    }

    private var landscape: some View {
        HStack(spacing: 10) {
            ZStack(alignment: .bottom) {
                LiveViewPane()
                    .overlay(alignment: .topLeading) {
                        ShotsPill(session: session).padding(10)
                    }
                if case .dial = strip {
                    stripView
                        .frame(height: 62)
                        .background(Palette.ground.opacity(0.82), in: RoundedRectangle(cornerRadius: 14))
                        .padding(10)
                } else {
                    stripView
                        .frame(height: 80)
                        .background(Palette.ground.opacity(0.82), in: RoundedRectangle(cornerRadius: 14))
                        .padding(10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(spacing: 6) { ForEach(Self.exposure, id: \.self) { readout($0) } }
                .frame(width: 88)
            VStack {
                Button { model.selectedTab = .library } label: { Image(systemName: "chevron.left").frame(width: 44, height: 40) }
                    .accessibilityLabel(tr("Thư viện"))
                Spacer()
                looksButton
                Spacer()
                ShutterButton()
                Spacer()
                cameraButton
                Spacer()
                LastCaptureButton()
            }
            .frame(width: 92)
        }
        .padding(.vertical, 8)
    }
}

private struct ShotsPill: View {
    @ObservedObject var session: CanonEOSSession
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(Palette.focus).frame(width: 8, height: 8)
            BatteryIndicator(percent: session.batteryPercent, coarse: session.batteryIsCoarse)
            if let shots = session.values[.availableShots] { Text(tr("còn %@", "\(shots)")) }
        }
        .font(.footnote.weight(.semibold))
        .padding(.horizontal, 10).frame(height: 30)
        .background(Palette.ground.opacity(0.75), in: RoundedRectangle(cornerRadius: 9))
    }
}

/// Exposure compensation on a -3...+3 scale. While tracking a face, a slow shutter speed shows a
/// warning here instead, with a one-tap fix.
private struct MeterRow: View {
    @ObservedObject var session: CanonEOSSession
    @ObservedObject private var theme = Theme.shared
    /// 1/250 s in Canon's code; larger codes are faster.
    private static let safeShutter: UInt32 = 0x78

    private var isSlow: Bool {
        guard let tv = session.values[.shutterSpeed], tv >= 0x10, tv < Self.safeShutter else { return false }
        return session.values[.focusMode] == 1 && session.values[.afMethod] == 2
            && session.options(for: .shutterSpeed).contains(Self.safeShutter)
    }

    var body: some View {
        if isSlow {
            HStack {
                Text(tr("%@ có thể làm nhoè người đang chạy.", shortValue(.shutterSpeed, session.values[.shutterSpeed])))
                    .font(.footnote).lineLimit(2)
                Spacer()
                Button(tr("Dùng 1/250")) { Task { await session.set(.shutterSpeed, Self.safeShutter) } }
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12).frame(height: 34)
                    .foregroundStyle(Palette.ink)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(.horizontal, 16)
        } else {
            Canvas { ctx, size in
                let mid = size.width / 2, unit = (size.width - 24) / 6
                for i in -9...9 {
                    let x = mid + CGFloat(i) * unit / 3
                    let whole = i % 3 == 0
                    ctx.fill(Path(CGRect(x: x - 0.75, y: whole ? 13 : 17, width: 1.5, height: whole ? 9 : 5)),
                             with: .color(whole ? Palette.text : Palette.dim.opacity(0.7)))
                    if whole, i != 0, abs(i) != 6 {
                        ctx.draw(Text(i > 0 ? "+\(i / 3)" : "\(i / 3)").font(.system(size: 11)).foregroundColor(Palette.dim),
                                 at: CGPoint(x: x, y: 31))
                    }
                }
                ctx.draw(Text("0").font(.system(size: 11)).foregroundColor(Palette.dim), at: CGPoint(x: mid, y: 31))
                let x = mid + CGFloat(max(-3, min(3, ev))) * unit
                var tri = Path()
                tri.move(to: CGPoint(x: x - 6, y: 1))
                tri.addLine(to: CGPoint(x: x + 6, y: 1))
                tri.addLine(to: CGPoint(x: x, y: 10))
                tri.closeSubpath()
                ctx.fill(tri, with: .color(theme.accent))
            }
            .padding(.horizontal, 16)
            .accessibilityLabel(tr("Bù sáng"))
            .accessibilityValue(shortValue(.exposureCompensation, session.values[.exposureCompensation]))
        }
    }

    private var ev: Double {
        session.values[.exposureCompensation].map { Double(Int8(bitPattern: UInt8(truncatingIfNeeded: $0))) / 8 } ?? 0
    }
}

/// Last used, built-in and saved setups. The one that matches the camera right now is filled.
private struct SetupStrip: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var session: CanonEOSSession
    var body: some View { Inner(store: model.setups, session: session) }

    private struct Inner: View {
        @EnvironmentObject var model: AppModel
        @ObservedObject var store: SetupStore
        @ObservedObject var session: CanonEOSSession
        @State private var naming = false
        @State private var name = ""

        var body: some View {
            let active = store.all.first { store.matches($0, session) }?.id
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(store.all) { setup in
                        ChoiceChip(title: tr(setup.name), isOn: setup.id == active) { apply(setup) }
                            .contextMenu {
                                if store.saved.contains(setup) {
                                    Button(role: .destructive) { store.remove(setup) } label: {
                                        Label(tr("Xoá thiết lập này"), systemImage: "trash")
                                    }
                                }
                            }
                    }
                    Button(tr("Lưu hiện tại")) { name = ""; naming = true }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.dim)
                        .padding(.horizontal, 10).frame(minHeight: 44)
                }
                .padding(.horizontal, 12)
            }
            .alert(tr("Lưu thiết lập hiện tại"), isPresented: $naming) {
                TextField(tr("Tên"), text: $name)
                Button(tr("Lưu")) {
                    let n = name.trimmingCharacters(in: .whitespaces)
                    if !n.isEmpty { store.saveCurrent(name: n, from: session) }
                }
                Button(tr("Huỷ"), role: .cancel) {}
            }
        }

        private func apply(_ setup: ShootSetup) {
            Task {
                let skipped = await store.apply(setup, to: session)
                if !skipped.isEmpty {
                    model.say(tr("Chế độ này của máy ảnh không cho đổi: %@", skipped.map(propName).joined(separator: ", ")))
                }
            }
        }
    }
}

/// Favorite styles over live view, so a style can be tried without leaving the camera.
private struct LookStrip: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var looks: LookStore
    @StateObject private var thumbs = StyleThumbnails()
    @ObservedObject private var theme = Theme.shared

    private var shown: [LookStore.Selection] {
        var list: [LookStore.Selection] = [.builtIn(.neutral)] + looks.favoriteLooks.filter { !$0.isNeutral }
        if !list.contains(looks.selection) { list.append(looks.selection) }
        return list
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(shown, id: \.id) { s in
                    LookTile(selection: s, isOn: looks.selection == s, width: 78, height: 50, thumbs: thumbs) {
                        looks.selection = s
                        model.previewLook = true
                    }
                }
                Button { model.selectedTab = .styles } label: {
                    Text(tr("Thêm style")).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
                        .frame(width: 78, height: 50)
                        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
        }
    }
}

// MARK: - One-hand pad

/// The lower half of the screen as the shutter, for eyes on the subject instead of the phone:
/// tap to shoot, hold to keep the shutter pressed (a burst in continuous drive), slide up or
/// down for exposure compensation, sent when the finger lifts.
private struct ShootPad: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var session: CanonEOSSession
    @AppStorage("shoot.pad") private var pad = true
    @ObservedObject private var theme = Theme.shared

    @State private var down = false
    @State private var holding = false
    @State private var holdTask: Task<Void, Never>?
    /// Value picked while sliding; nil when not sliding.
    @State private var sliding: UInt32?
    @State private var startIndex = 0
    private let haptics = UISelectionFeedbackGenerator()

    private var evOptions: [UInt32] {
        session.options(for: .exposureCompensation).sorted { signed($0) < signed($1) }
    }
    private func signed(_ v: UInt32) -> Int { Int(Int8(bitPattern: UInt8(truncatingIfNeeded: v))) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                ForEach(ShootDeck.exposure, id: \.self) { p in
                    if p != .shutterSpeed { Spacer(minLength: 4) }
                    Text(p == .iso ? "ISO " + shortValue(p, session.values[p])
                         : p == .exposureCompensation ? shortValue(p, sliding ?? session.values[p]) + " EV"
                         : shortValue(p, session.values[p]))
                        .foregroundStyle(p == .exposureCompensation ? theme.accent : Palette.text)
                }
            }
            .font(.system(size: 21, weight: .semibold).width(.condensed).monospacedDigit())
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, 16).frame(height: 48)

            surface.padding(.horizontal, 10)

            HStack(spacing: 14) {
                LastCaptureButton(size: 48)
                VStack(alignment: .leading, spacing: 1) {
                    Text(setupName).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text([CanonProp.focusMode, .afMethod, .driveMode].map { shortValue($0, session.values[$0]) }.joined(separator: ", "))
                        .font(.footnote).foregroundStyle(Palette.dim).lineLimit(1)
                }
                Spacer()
                Button(tr("Mọi nút")) { pad = false }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14).frame(height: 44)
                    .background(Palette.panel, in: RoundedRectangle(cornerRadius: 10))
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 16).frame(height: 68)
        }
    }

    private var setupName: String {
        model.setups.all.first { model.setups.matches($0, session) }.map { tr($0.name) } ?? tr("Thiết lập của anh")
    }

    private var surface: some View {
        let lit = down && sliding == nil
        return RoundedRectangle(cornerRadius: 28)
            .fill(lit ? theme.accent : Palette.panel)
            .overlay(alignment: .leading) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(title).font(.system(size: sliding == nil ? 38 : 64, weight: .bold).width(.condensed)).lineLimit(1).minimumScaleFactor(0.5)
                    Text(hint).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(lit ? Palette.ink : Palette.text)
                .padding(.leading, 24).padding(.trailing, 60)
            }
            .overlay(alignment: .trailing) {
                if evOptions.count > 1 { scale(lit).frame(width: 26, height: 190).padding(.trailing, 16) }
            }
            .contentShape(RoundedRectangle(cornerRadius: 28))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if !down { press() }
                    if !holding, abs(g.translation.height) > 14, evOptions.count > 1 { slide(g.translation.height) }
                }
                .onEnded { _ in lift() })
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(tr("Vùng chụp"))
            .accessibilityHint(hint)
            .accessibilityAction { fire() }
            .onDisappear { if holding { model.shutterUp() } }
    }

    private var isVideo: Bool { model.captureMode == .video }

    private var title: String {
        if let sliding { return shortValue(.exposureCompensation, sliding) + " EV" }
        if isVideo { return model.isRecording ? tr("Chạm để dừng") : tr("Chạm để quay") }
        return holding ? tr("Đang chụp…") : tr("Chạm để chụp")
    }

    private var hint: String {
        if sliding != nil { return tr("Thả tay để giữ mức này") }
        if holding { return tr("Nhấc tay để dừng") }
        var parts: [String] = []
        if !isVideo, let d = session.values[.driveMode], CanonValues.isContinuousDrive(d) { parts.append(tr("Giữ để chụp liên tiếp.")) }
        if evOptions.count > 1 { parts.append(tr("Vuốt lên xuống để chỉnh sáng.")) }
        return parts.joined(separator: " ")
    }

    private func scale(_ lit: Bool) -> some View {
        Canvas { ctx, size in
            let color = lit ? Palette.ink : Palette.text
            let unit = (size.height - 12) / 6, mid = size.height / 2
            for i in -3...3 {
                let w: CGFloat = i == 0 ? 14 : 8
                ctx.fill(Path(CGRect(x: size.width - w, y: mid + CGFloat(i) * unit - 1, width: w, height: 2)), with: .color(color.opacity(0.65)))
            }
            let ev = Double(signed(sliding ?? session.values[.exposureCompensation] ?? 0)) / 8
            let y = mid - CGFloat(max(-3, min(3, ev))) * unit
            ctx.fill(Path(ellipseIn: CGRect(x: 0, y: y - 5, width: 10, height: 10)), with: .color(color))
        }
        .accessibilityHidden(true)
    }

    private func press() {
        down = true
        startIndex = evOptions.firstIndex(of: session.values[.exposureCompensation] ?? 0) ?? evOptions.count / 2
        guard !isVideo else { return }
        holdTask = Task {
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled, down, sliding == nil else { return }
            holding = true
            model.shutterDown()
        }
    }

    private func slide(_ dy: CGFloat) {
        holdTask?.cancel()
        let i = max(0, min(evOptions.count - 1, startIndex - Int((dy / 20).rounded())))
        if sliding != evOptions[i] { haptics.selectionChanged() }
        sliding = evOptions[i]
    }

    private func lift() {
        holdTask?.cancel()
        holdTask = nil
        down = false
        if let v = sliding {
            sliding = nil
            if v != session.values[.exposureCompensation] { Task { await session.set(.exposureCompensation, v) } }
        } else if holding {
            holding = false
            model.shutterUp()
        } else {
            fire()
        }
    }

    private func fire() {
        if isVideo {
            Task { await model.shutter() }
        } else {
            model.shutterDown()
            model.shutterUp()
        }
    }
}

// MARK: - Camera settings sheet

/// Every other camera and live view setting, in three groups. Choices come from the camera, so
/// only what it accepts in the current mode is offered.
struct CameraSheet: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var session: CanonEOSSession
    @Environment(\.dismiss) private var dismiss
    @AppStorage("shoot.sheetTab") private var tab = 0
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(tr("Thiết lập máy ảnh")).font(.title3.bold())
                Spacer()
                Button(tr("Xong")) { dismiss() }.font(.body.weight(.semibold)).foregroundStyle(theme.accent).frame(minHeight: 44)
            }
            .padding(.horizontal, 16).padding(.top, 14)
            Picker("", selection: $tab) {
                Text(tr("Lấy nét")).tag(0)
                Text(tr("Màu")).tag(1)
                Text(tr("Hiển thị")).tag(2)
            }
            .pickerStyle(.segmented)
            .padding(16)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch tab {
                    case 0: focusRows
                    case 1: colorRows
                    default: displayRows
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .foregroundStyle(Palette.text)
        .background(Palette.card.ignoresSafeArea())
        .presentationDetents([.fraction(0.72), .large])
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var focusRows: some View {
        ChoiceRow(title: tr("Chụp"), values: CaptureMode.allCases, selected: model.captureMode,
                  label: { $0 == .photo ? tr("Chụp ảnh") : tr("Quay live view") }) { m in
            if !model.isRecording { model.captureMode = m }
        }
        row(.focusMode)
        row(.afMethod)
        row(.driveMode)
    }

    @ViewBuilder
    private var colorRows: some View {
        row(.whiteBalance)
        row(.pictureStyle)
        row(.meteringMode)
    }

    @ViewBuilder
    private func row(_ p: CanonProp) -> some View {
        let options = session.options(for: p)
        if options.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(propName(p)).font(.footnote).foregroundStyle(Palette.dim)
                Text(tr("%@. Máy ảnh không cho đổi ở chế độ này.", shortValue(p, session.values[p]))).font(.subheadline)
            }
            .padding(.horizontal, 16)
        } else {
            ChoiceRow(title: propName(p), values: options, selected: session.values[p], label: { shortValue(p, $0) }) { v in
                Task { await session.set(p, v) }
            }
        }
    }

    @ViewBuilder
    private var displayRows: some View {
        ChoiceRow(title: tr("Phóng to để kiểm tra nét"), values: [UInt32(1), 5, 10], selected: session.zoom, label: { "\($0)x" }) { z in
            Task { await session.setZoom(z) }
        }
        ChoiceRow(title: tr("Lưới bố cục"), values: GridStyle.allCases, selected: model.grid, label: { tr($0.rawValue) }) { model.grid = $0 }
        ChoiceRow(title: tr("Thước cân bằng của máy ảnh"), values: [false, true], selected: model.showCameraLevel, label: onOff) { model.showCameraLevel = $0 }
        ChoiceRow(title: tr("Lật ngang live view"), values: [false, true], selected: model.mirrorLiveView, label: onOff) { model.mirrorLiveView = $0 }
        ChoiceRow(title: tr("Khi chạm vào live view"), values: TapAction.allCases, selected: model.tapAction, label: { tr($0.rawValue) }) { model.tapAction = $0 }
        ChoiceRow(title: tr("Live view hiện trên"), values: [CanonEVFOutput.host, .camera, .both], selected: model.liveOutput, label: outputName) { model.liveOutput = $0 }
        ChoiceRow(title: tr("Lưu ảnh vào"), values: [CanonCaptureDestination.card, .host, .both], selected: session.destination, label: destinationName) { d in
            Task { await session.setDestination(d) }
        }
        Text(session.liveSize == .zero ? tr("Live view chưa bật.") :
                tr("Live view: %@×%@, %@ hình/giây. Video quay trên điện thoại lấy từ luồng này, không có tiếng.",
                   "\(Int(session.liveSize.width))", "\(Int(session.liveSize.height))", "\(Int(session.liveFPS.rounded()))"))
            .font(.footnote).foregroundStyle(Palette.dim).padding(.horizontal, 16)
    }

    private func onOff(_ on: Bool) -> String { on ? tr("Bật") : tr("Tắt") }

    private func outputName(_ o: CanonEVFOutput) -> String {
        switch o {
        case .host: return tr("Điện thoại")
        case .camera: return tr("Máy ảnh")
        case .both: return tr("Cả hai")
        }
    }

    private func destinationName(_ d: CanonCaptureDestination) -> String {
        switch d {
        case .card: return tr("Thẻ nhớ")
        case .host: return tr("Điện thoại")
        case .both: return tr("Cả hai (thử)")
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
                if let session = model.session, model.showCameraLevel { CameraLevelOverlay(session: session) }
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
                if let session = model.session { LiveMessages(session: session, captures: model.captures) }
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
    }

    static func fit(aspect: CGFloat, in size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return .zero }
        if size.width / size.height > aspect {
            return CGSize(width: size.height * aspect, height: size.height)
        }
        return CGSize(width: size.width, height: size.width / aspect)
    }
}

/// Everything that is said over the picture: a change made on the camera, a saved photo, an
/// error, the magnification in use and downloads still running.
private struct LiveMessages: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var session: CanonEOSSession
    @ObservedObject var captures: CaptureCoordinator

    var body: some View {
        ZStack {
            VStack {
                HStack {
                    Spacer()
                    if captures.pending > 0 {
                        Label("\(captures.pending)", systemImage: "arrow.down.circle")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 8).frame(height: 28)
                            .background(Palette.ground.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                Spacer()
                HStack {
                    Spacer()
                    if session.zoom > 1 {
                        Button { Task { await session.setZoom(1) } } label: {
                            Text(tr("%@x, về toàn hình", "\(session.zoom)")).font(.footnote.weight(.semibold))
                                .padding(.horizontal, 12).frame(height: 40)
                                .background(Palette.ground.opacity(0.8), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .notice(model.notice ?? session.lastError ?? captures.lastMessage)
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

    @ObservedObject private var theme = Theme.shared
    @State private var drag: CGFloat = 0
    @State private var pending: UInt32?
    @State private var lastHaptic = 0
    private let haptics = UISelectionFeedbackGenerator()

    /// Spacing between values, wide enough for the longest label so names such as white balance
    /// presets never overlap (about 7.5 pt per character at this font size, plus a gap).
    private var step: CGFloat {
        if icon != nil { return 64 }
        let longest = values.map { label($0).count }.max() ?? 4
        return max(66, CGFloat(longest) * 9 + 20)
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
                                    .foregroundStyle(i == centered ? theme.accent : Color.white.opacity(0.75))
                                    .accessibilityLabel(label(v))
                            } else {
                                Text(label(v))
                                    .font(.system(size: 17, weight: .semibold).width(.condensed).monospacedDigit())
                                    .foregroundStyle(i == centered ? theme.accent : Color.white.opacity(0.8))
                                    .lineLimit(1).fixedSize()
                            }
                            Rectangle().fill(i == centered ? theme.accent : Color.white.opacity(0.5))
                                .frame(width: 1, height: i == centered ? 12 : 7)
                        }
                        .position(x: x, y: geo.size.height / 2)
                        .onTapGesture { commit(i) }
                    }
                }
                Image(systemName: "arrowtriangle.down.fill")
                    .font(.system(size: 8)).foregroundStyle(theme.accent)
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
        .frame(maxHeight: .infinity)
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
        let sent = values[i]
        pending = sent
        onCommit(sent)
        // If the camera refused the value, or a newer change came in, show what it really has.
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if pending == sent { pending = nil }
        }
    }
}

/// White "AF" disc: half press to focus at the last AF point (or the middle).
private struct AFButton: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Button { Task { await model.autofocusNow() } } label: {
            Text("AF").font(.system(size: 17, weight: .bold))
                .foregroundStyle(Palette.text)
                .frame(width: 52, height: 52)
                .background(Palette.panel, in: Circle())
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

private struct LastCaptureButton: View {
    var size: CGFloat = 60
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var captures: CaptureCoordinator
    @State private var image: UIImage?

    private var latest: CapturedItem? { captures.visibleItems.first { $0.kind != .raw && $0.kind != .video } }

    var body: some View {
        Button {
            model.selectedTab = .library
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.15))
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo.on.rectangle.angled").font(.system(size: 26)).foregroundStyle(.white)
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(white: 0.45), lineWidth: 2))
        }
        .task(id: latest?.id) {
            if let latest { image = await Thumbnail.image(for: latest, maxPixel: 300) } else { image = nil }
        }
        .accessibilityLabel(tr("Ảnh vừa chụp"))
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
