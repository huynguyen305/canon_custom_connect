import Foundation
import Combine
import SwiftUI
import CoreImage
import ImageCaptureCore
import UIKit
import EOSCore

enum TapAction: String, CaseIterable, Identifiable {
    case focus = "Chạm lấy nét"
    case shoot = "Chạm chụp"
    case none = "Tắt chạm"
    var id: String { rawValue }
}

/// Size of JPEGs saved to the phone, for new shots and for photos saved from the card,
/// over cable or Wi-Fi. RAW files keep their full size.
enum SaveSize: Int, CaseIterable, Identifiable {
    case full = 0, mp5 = 5, mp3 = 3, mp1 = 1
    static let storageKey = "saveSize"
    var id: Int { rawValue }
    var label: String { self == .full ? tr("Nguyên bản") : "\(rawValue)MP" }
    /// Long edge for the RP's 3:2 frame: 2739 x 1826 is 5.0 MP, 2121 x 1414 is 3.0 MP, 1225 x 816 is 1.0 MP.
    var longEdge: Int? {
        switch self {
        case .full: return nil
        case .mp5: return 2739
        case .mp3: return 2121
        case .mp1: return 1225
        }
    }
    static var current: SaveSize {
        SaveSize(rawValue: UserDefaults.standard.integer(forKey: storageKey)) ?? .full
    }
}

enum AppTab: Hashable {
    case capture, library, styles
}

/// Pages of the settings screen, which opens over the tabs.
enum SettingsPage: String, Identifiable {
    case main, connection, storage, diagnostics
    var id: String { rawValue }
}

/// How long the camera may stay idle before it turns itself off while connected.
/// `.camera` leaves the camera's own menu setting alone.
enum CameraSleep: Int, CaseIterable, Identifiable {
    case camera = -1
    case min3 = 180
    case min10 = 600
    case never = 0
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .camera: return tr("Theo cài đặt máy ảnh")
        case .min3: return tr("Sau 3 phút")
        case .min10: return tr("Sau 10 phút")
        case .never: return tr("Không tự tắt")
        }
    }
}

enum CaptureMode: String, CaseIterable, Identifiable {
    case photo = "ẢNH"
    case video = "VIDEO"
    var id: String { rawValue }
}

/// The AF box drawn where the user tapped. `point` is 0...1 on the live view image.
struct FocusMark: Equatable {
    enum State { case focusing, focused, failed }
    let id = UUID()
    let point: CGPoint
    var state: State
}

/// Ties the camera link, Canon session, capture pipeline and looks together for the UI.
/// The newest live view frame, kept apart from `AppModel` so that 30 frames a second redraw
/// only the picture, not every screen that watches the app's state.
@MainActor
final class LiveFeed: ObservableObject {
    @Published var image: CGImage?
}

@MainActor
final class AppModel: ObservableObject {
    @Published var status = tr("Chưa kết nối")

    /// Redraws the status line in the newly chosen language.
    func languageChanged() {
        if let s = session {
            status = tr("Đã kết nối %@ qua %@", "\(s.transport.displayName)", "\(s.transport.kind.rawValue)")
        } else if !reconnecting {
            status = tr("Chưa kết nối")
        }
    }
    @Published private(set) var session: CanonEOSSession?
    let feed = LiveFeed()
    /// Width / height of the live view frames; changes only when the frame size does.
    @Published private(set) var liveAspect: CGFloat = 1.5
    /// Whether a live view frame is showing; changes only when that flips.
    @Published private(set) var hasLiveImage = false
    private(set) var liveImage: CGImage? {
        get { feed.image }
        set {
            feed.image = newValue
            let has = newValue != nil
            if has != hasLiveImage { hasLiveImage = has }
            if let f = newValue {
                let a = CGFloat(f.width) / CGFloat(max(f.height, 1))
                if abs(a - liveAspect) > 0.01 { liveAspect = a }
            }
        }
    }
    /// A styled frame is being rendered; newer frames are dropped meanwhile instead of queueing.
    private var styling = false
    /// The app is in the background or another app covers it.
    private(set) var isInBackground = false
    /// Live view was on when the app left the screen, so it comes back with the app.
    private var resumeLiveView = false
    @Published var previewLook = UserDefaults.standard.object(forKey: "ui.previewLook") as? Bool ?? true {
        didSet { UserDefaults.standard.set(previewLook, forKey: "ui.previewLook") }
    }
    @Published var grid: GridStyle = GridStyle(rawValue: UserDefaults.standard.string(forKey: "ui.grid") ?? "") ?? .thirds {
        didSet {
            UserDefaults.standard.set(grid.rawValue, forKey: "ui.grid")
            if grid != .none { lastGrid = grid }
        }
    }
    /// The grid that the grid button brings back.
    private var lastGrid: GridStyle = .thirds
    func toggleGrid() { grid = grid == .none ? lastGrid : .none }
    @Published var tapAction: TapAction = TapAction(rawValue: UserDefaults.standard.string(forKey: "ui.tapAction") ?? "") ?? .focus {
        didSet { UserDefaults.standard.set(tapAction.rawValue, forKey: "ui.tapAction") }
    }
    /// Settings screen to show over the tabs.
    @Published var settings: SettingsPage?
    /// Short message on the shooting screen; clears itself.
    @Published private(set) var notice: String?
    private var noticeClear: Task<Void, Never>?
    func say(_ text: String) {
        notice = text
        noticeClear?.cancel()
        noticeClear = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }
    @Published private(set) var isRecording = false
    @Published private(set) var recordingStartedAt: Date?
    @Published var selectedTab: AppTab = .capture { didSet { updatePolling() } }
    @Published var captureMode: CaptureMode = .photo
    @Published private(set) var focusMark: FocusMark?
    /// Flip live view left to right (display only), like Canon's mirror button.
    @Published var mirrorLiveView = false
    /// Where live view is shown: 2 = phone, 1 = camera screen, 3 = both. Remembered.
    @Published var liveOutput: CanonEVFOutput =
        CanonEVFOutput(rawValue: UInt32(UserDefaults.standard.integer(forKey: "ui.liveOutput"))) ?? .host {
        didSet {
            UserDefaults.standard.set(Int(liveOutput.rawValue), forKey: "ui.liveOutput")
            if liveOutput == .camera { liveImage = nil }
            if let s = session { let o = liveOutput; Task { await s.setLiveOutput(o) } }
        }
    }
    /// Running burst: the shutter is held down on the camera.
    @Published private(set) var shutterHeld = false

    /// Camera address on Wi-Fi (EOS Utility mode). Remembered between launches.
    @Published var wifiHost = UserDefaults.standard.string(forKey: "wifi.host") ?? ""
    @Published private(set) var wifiBusy = false
    /// "12/253" while the subnet is being searched.
    @Published private(set) var wifiProgress: String?
    /// Show the camera's own electronic level on live view, when the camera sends it.
    @Published var showCameraLevel = UserDefaults.standard.object(forKey: "ui.showCameraLevel") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showCameraLevel, forKey: "ui.showCameraLevel") }
    }

    /// True while the app waits for a Wi-Fi camera that went away (turned off, asleep, out of range).
    @Published private(set) var reconnecting = false
    /// Over Wi-Fi: lighter live view (fewer event polls, smaller decode) for more frames per second.
    @Published var preferFrameRate = UserDefaults.standard.object(forKey: "wifi.preferFPS") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(preferFrameRate, forKey: "wifi.preferFPS")
            session?.preferFrameRate = preferFrameRate
        }
    }
    private var reconnectTask: Task<Void, Never>?
    /// Camera auto power off while connected. The camera's own value is remembered and put back.
    @Published var cameraSleep = CameraSleep(rawValue: UserDefaults.standard.object(forKey: "camera.sleep") as? Int ?? -1) ?? .camera {
        didSet {
            UserDefaults.standard.set(cameraSleep.rawValue, forKey: "camera.sleep")
            if let s = session { Task { await applyCameraSleep(s) } }
        }
    }

    var isWiFi: Bool { session?.transport.kind == .wifi }

    let looks = LookStore()
    let setups = SetupStore()
    private var changeWatch: AnyCancellable?
    let card = CardBrowser()
    lazy var captures = CaptureCoordinator(looks: looks)

    private let usb = USBCameraLink()
    private let recorder = LiveViewRecorder()
    private let ciContext = CIContext()
    private var batteryTask: Task<Void, Never>?
    private var pressTask: Task<Bool, Never>?

    init() {
        usb.onStatus = { [weak self] text in
            Task { @MainActor in
                // The USB watcher runs all the time; its messages must not cover a Wi-Fi session's status.
                guard let self, !self.isWiFi else { return }
                self.status = text
            }
        }
        usb.onCameraReady = { [weak self] cam in Task { @MainActor in await self?.cameraReady(cam) } }
        usb.onCameraGone = { [weak self] in
            Task { @MainActor in
                guard let self, !self.isWiFi else { return }
                self.disconnect(message: tr("Đã rút cáp"))
            }
        }
        // ImageCaptureCore reads the card's list by itself; the app only looks at it once the
        // Card tab is open, and then at most a few times a second.
        usb.onCatalogChanged = { [weak self] _ in Task { @MainActor in self?.card.scheduleRefresh() } }
        // Watch the USB port from launch: plugging the camera in connects it, no tap needed.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            self?.usb.start()
        }
        StorageCleaner.runWeeklyIfDue()
        Demo.seed()
        if Demo.env["DEMO_CAMERA"] != nil {
            let cam = FakeCamera()
            Task { @MainActor in
                await begin(with: cam)
                card.demoFill()
                // A turn of the dial on the camera.
                if Demo.env["DEMO_DIAL"] != nil { try? await Task.sleep(nanoseconds: 6_000_000_000); cam.event(.iso, 0x78) }
            }
        }
    }

    // MARK: Connection

    func connectUSB() {
        usb.start()
    }

    // MARK: Wi-Fi (EOS Utility mode, PTP/IP)

    /// Searches the phone's Wi-Fi network for the camera, then connects.
    func findCameraOnWiFi() async {
        guard !wifiBusy else { return }
        guard let ip = WiFiFinder.localIPv4() else {
            status = tr("Điện thoại chưa vào Wi-Fi. Vào Cài đặt > Wi-Fi, chọn mạng của máy ảnh rồi thử lại.")
            return
        }
        wifiBusy = true
        status = tr("Đang tìm máy ảnh trên mạng %@…", "\(ip)")
        DebugLog.note("Wi-Fi: phone is \(ip), searching")
        let saved = wifiHost.isEmpty ? nil : wifiHost
        let found = await WiFiFinder.find(near: ip, preferring: saved) { done, total in
            Task { @MainActor [weak self] in self?.wifiProgress = "\(done)/\(total)" }
        }
        wifiProgress = nil
        wifiBusy = false
        guard let found else {
            status = tr("Không thấy máy ảnh. Kiểm tra máy ảnh đang ở màn hình chờ kết nối EOS Utility và điện thoại đã vào đúng Wi-Fi.")
            return
        }
        wifiHost = found.host
        await connectWiFi()
    }

    /// Connects to `wifiHost`: discovery first (the camera ignores a bare PTP/IP request), then pairing.
    func connectWiFi() async {
        let host = wifiHost.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !wifiBusy else { return }
        stopReconnecting()
        if session != nil { disconnect() }
        UserDefaults.standard.set(host, forKey: "wifi.host")
        wifiBusy = true
        defer { wifiBusy = false }
        let t = PTPIPTransport(host: host)
        status = tr("Đang hỏi máy ảnh ở %@…", "\(host)")
        do {
            let d = try await t.discover()
            switch d.mode {
            case .eosUtility: break
            case .ccapi:
                status = tr("Máy ảnh ở %@ đang bật CCAPI, không phải EOS Utility. Vẫn thử kết nối…", "\(host)")
            case .other:
                status = tr("Máy ảnh ở %@ chưa ở chế độ Remote control (EOS Utility). Vẫn thử kết nối…", "\(host)")
            }
        } catch {
            // Some bodies may not answer the description request; the pairing step still decides.
            DebugLog.note("Wi-Fi: discovery failed: \(error)")
        }
        status = tr("Nếu máy ảnh hỏi ghép đôi, bấm OK trên máy ảnh (chờ tối đa 60 giây)…")
        do {
            try await t.connect(pairingWait: 60)
        } catch {
            t.close()
            DebugLog.note("Wi-Fi: connect failed: \(error)")
            status = tr("Kết nối Wi-Fi không thành công: %@", "\(error.localizedDescription)")
            return
        }
        card.detach()
        await begin(with: t)
    }

    // MARK: Wi-Fi reconnect

    /// The camera stopped answering. Keep the screen calm and quietly try again until it is back.
    private func wifiLinkLost(_ transport: PTPIPTransport) {
        guard let s = session, s.transport === transport else { return }
        batteryTask?.cancel()
        batteryTask = nil
        s.stop()
        transport.close()
        session = nil
        liveImage = nil
        card.detach()
        if isRecording { Task { await toggleRecording() } }
        reconnecting = true
        status = tr("Máy ảnh đã tắt hoặc mất Wi-Fi. App sẽ tự nối lại khi máy bật lên.")
        DebugLog.note("Wi-Fi: waiting for the camera to come back")
        startReconnecting()
    }

    private func startReconnecting() {
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            let started = Date()
            var attempt = 0
            while !Task.isCancelled, Date().timeIntervalSince(started) < 15 * 60 {
                attempt += 1
                guard let self else { return }
                if await self.tryReconnect(scan: attempt % 8 == 0) { return }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
            guard let self, !Task.isCancelled else { return }
            self.reconnecting = false
            self.status = tr("Sau 15 phút máy ảnh chưa bật lại. Khi sẵn sàng, anh kết nối lại từ màn Chụp.")
        }
    }

    /// One quiet attempt: the saved address first; every eighth try, search the whole network
    /// in case the camera got a new address from the router.
    private func tryReconnect(scan: Bool) async -> Bool {
        var host = wifiHost
        if scan, let ip = WiFiFinder.localIPv4(),
           let found = await WiFiFinder.find(near: ip, preferring: host, progress: { _, _ in }) {
            host = found.host
        }
        guard !host.isEmpty, !Task.isCancelled,
              let d = try? await PTPIPTransport.fetchDescription(host: host, timeout: 1.5),
              d.mode == .eosUtility else { return false }
        DebugLog.note("Wi-Fi: camera is back at \(host), reconnecting")
        let t = PTPIPTransport(host: host)
        await PTPIPTransport.ssdpSearch(host: host)
        do {
            // Same identity as before, so the camera reconnects without asking again.
            try await t.connect(pairingWait: 20)
        } catch {
            t.close()
            DebugLog.note("Wi-Fi: reconnect failed: \(error)")
            return false
        }
        guard !Task.isCancelled else { t.close(); return false }
        wifiHost = host
        UserDefaults.standard.set(host, forKey: "wifi.host")
        reconnecting = false
        reconnectTask = nil
        await begin(with: t)
        status = tr("Đã nối lại với máy ảnh qua Wi-Fi")
        return true
    }

    func stopReconnecting() {
        reconnectTask?.cancel()
        reconnectTask = nil
        if reconnecting {
            reconnecting = false
            status = tr("Đã dừng chờ máy ảnh")
        }
    }

    /// Card tab over Wi-Fi: start reading the card only when the tab is opened, so the listing
    /// does not slow live view down.
    func prepareCard() {
        guard let s = session, !card.isAttached else { return }
        if s.transport.kind == .wifi {
            card.attach(transport: s.transport)
        } else if let cam = usbCamera {
            card.attach(cam, ptp: s.transport)
        }
    }

    private weak var usbCamera: ICCameraDevice?

    /// Forgets this phone's pairing identity so the camera asks again on the next connection.
    func forgetWiFiPairing() {
        PTPIPTransport.resetIdentity()
        status = tr("Đã quên ghép đôi. Lần kết nối sau máy ảnh sẽ hỏi lại; nên xoá thiết bị cũ trong menu Wi-Fi của máy ảnh.")
    }

    private func cameraReady(_ cam: ICCameraDevice) async {
        stopReconnecting()
        if isWiFi { disconnect(message: tr("Chuyển sang cáp USB-C")) }
        let t = USBPTPTransport(camera: cam)
        usbCamera = cam
        await begin(with: t)
    }

    private func begin(with transport: PTPTransport) async {
        let s = CanonEOSSession(transport: transport)
        s.preferFrameRate = preferFrameRate
        if let wifi = transport as? PTPIPTransport {
            wifi.onLinkLost = { [weak self, weak wifi] in
                Task { @MainActor in
                    guard let self, let wifi else { return }
                    self.wifiLinkLost(wifi)
                }
            }
        }
        s.onLiveFrame = { [weak self] frame in self?.handleFrame(frame) }
        captures.attach(s)
        session = s
        updatePolling()
        status = tr("Đã kết nối %@ qua %@", "\(transport.displayName)", "\(transport.kind.rawValue)")
        _ = await PhotoSaver.ensureAccess()
        await s.start()
        // The camera's own settings are shown; nothing is sent. "Last used" is one tap away.
        if setups.sessionStarted(s) { say(tr("Đang hiện thiết lập của máy ảnh")) }
        changeWatch = s.$cameraChange.compactMap { $0 }.sink { [weak self] c in
            self?.say(tr("%@ %@, chỉnh trên máy ảnh", propName(c.prop), shortValue(c.prop, c.value)))
        }
        await applyCameraSleep(s)
        startBatteryPolling(s)
    }

    private func startBatteryPolling(_ s: CanonEOSSession) {
        batteryTask?.cancel()
        guard let usb = s.transport as? USBPTPTransport else { return }
        batteryTask = Task { [weak s] in
            var logged: Int?
            while !Task.isCancelled {
                if let level = usb.batteryLevel {
                    if level != logged { DebugLog.note("iOS battery level \(level)"); logged = level }
                    // Canon's own BatteryPower wins once the camera has sent it.
                    if s?.values[.batteryPower] == nil { s?.batteryPercent = level }
                }
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
    }

    // MARK: Camera auto power off

    private static let originalSleepKey = "camera.sleepOriginal"

    /// Sets the camera's auto power off to the user's choice, keeping the camera's own value in
    /// UserDefaults; with "Theo cài đặt máy ảnh" it puts the saved value back.
    func applyCameraSleep(_ s: CanonEOSSession) async {
        let current = s.values[.autoPowerOff]
        let saved = UserDefaults.standard.object(forKey: Self.originalSleepKey) as? Int
        if cameraSleep == .camera {
            guard let saved else { return }
            if current != UInt32(saved) {
                await s.set(.autoPowerOff, UInt32(saved))
                DebugLog.note("Auto power off restored to \(saved) s")
            }
            UserDefaults.standard.removeObject(forKey: Self.originalSleepKey)
        } else {
            if saved == nil, let current {
                UserDefaults.standard.set(Int(current), forKey: Self.originalSleepKey)
            }
            let want = UInt32(cameraSleep.rawValue)
            if current != want {
                await s.set(.autoPowerOff, want)
                DebugLog.note("Auto power off -> \(want) s (camera had \(current.map(String.init) ?? "?"))")
            }
        }
    }

    /// Disconnect button: puts the camera's auto power off back first, then disconnects.
    func disconnectRestoringCamera() async {
        if let s = session, let saved = UserDefaults.standard.object(forKey: Self.originalSleepKey) as? Int {
            await s.set(.autoPowerOff, UInt32(saved))
            UserDefaults.standard.removeObject(forKey: Self.originalSleepKey)
            DebugLog.note("Auto power off restored to \(saved) s before disconnect")
        }
        disconnect()
    }

    func disconnect(message: String = tr("Đã ngắt kết nối")) {
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnecting = false
        batteryTask?.cancel()
        batteryTask = nil
        session?.stop()
        session?.transport.close()
        session = nil
        liveImage = nil
        card.detach()
        status = message
    }


    // MARK: Live view

    /// Shows a live view frame. With no style to preview, the camera's frame is shown as it is
    /// (no extra rendering). A styled frame is rendered off the main thread, and if the previous
    /// one is still rendering the frame is skipped rather than queued.
    private func handleFrame(_ frame: CGImage) {
        let base = CIImage(cgImage: frame)
        let styled = previewLook ? looks.apply(base) : base
        if isRecording { recorder.append(styled) }
        guard styled !== base else {
            liveImage = frame
            return
        }
        guard !styling else { return }
        styling = true
        let ctx = ciContext
        Task { [weak self] in
            let out = await Task.detached(priority: .userInitiated) { ctx.createCGImage(styled, from: styled.extent) }.value
            guard let self else { return }
            self.styling = false
            self.liveImage = out ?? frame
        }
    }

    // MARK: Power use

    /// Called when the app moves to or from the background. Live view stops in the background
    /// (unless recording) and starts again when the app comes back to the camera screen.
    func scenePhaseChanged(background: Bool) {
        guard background != isInBackground else { return }
        isInBackground = background
        if background {
            if let s = session, s.isLiveViewOn, !isRecording {
                resumeLiveView = true
                Task { await s.stopLiveView() }
            }
        } else if resumeLiveView {
            resumeLiveView = false
            if let s = session, selectedTab == .capture, liveOutput != .camera {
                let o = liveOutput
                Task { await s.setLiveOutput(o) }
            }
        }
        updatePolling()
    }

    /// The camera is asked for news quickly while its screen is open, less often elsewhere.
    /// New photos still arrive on other tabs, about a second later at most.
    private func updatePolling() {
        session?.idle = isInBackground || selectedTab != .capture
    }

    func toggleRecording() async {
        if isRecording {
            isRecording = false
            recordingStartedAt = nil
            if let url = await recorder.finish() {
                try? await PhotoSaver.saveVideo(at: url)
                status = tr("Đã lưu video live view vào Ảnh")
            }
        } else {
            guard let frame = liveImage else {
                status = tr("Bật live view trước khi quay")
                return
            }
            do {
                // H.264 needs even dimensions.
                try recorder.start(width: frame.width & ~1, height: frame.height & ~1)
                isRecording = true
                recordingStartedAt = Date()
                if let s = session {
                    DebugLog.note("Recording live view at \(frame.width)x\(frame.height), \(Int(s.liveFPS.rounded())) fps")
                }
            } catch {
                status = tr("Không quay được: %@", "\(error.localizedDescription)")
            }
        }
    }

    func handleTap(at point: CGPoint) async {
        guard let s = session else { return }
        switch tapAction {
        case .focus:
            await focus(s, at: point)
        case .shoot:
            await focus(s, at: point)
            await s.shoot(autofocus: false)
        case .none:
            break
        }
    }

    /// AF button: focus at the camera's current AF point. When the camera draws its own AF
    /// frames no extra box is shown (0.5.6 drew one in the middle, a second green box); otherwise
    /// a box marks the last tapped point, or the middle.
    func autofocusNow() async {
        guard let s = session else { return }
        guard s.afFrames.isEmpty else {
            _ = await s.autofocus()
            return
        }
        let point = lastTapPoint ?? CGPoint(x: 0.5, y: 0.5)
        let mark = FocusMark(point: point, state: .focusing)
        focusMark = mark
        let ok = await s.autofocus()
        guard focusMark?.id == mark.id else { return }
        if !s.afFrames.isEmpty {
            focusMark = nil
            return
        }
        focusMark?.state = ok ? .focused : .failed
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        if focusMark?.id == mark.id { focusMark = nil }
    }

    private var lastTapPoint: CGPoint?

    private func focus(_ s: CanonEOSSession, at point: CGPoint) async {
        lastTapPoint = point
        let mark = FocusMark(point: point, state: .focusing)
        focusMark = mark
        let ok = await s.focus(at: point)
        guard focusMark?.id == mark.id else { return }
        // One indicator only: when the camera draws its own AF frames, those show the result
        // (green where it focused). The tap box was only the "working" pulse; drop it now so two
        // green boxes never show at different places.
        if !s.afFrames.isEmpty {
            focusMark = nil
            return
        }
        focusMark?.state = ok ? .focused : .failed
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        if focusMark?.id == mark.id { focusMark = nil }
    }

    /// Finger down on the shutter in photo mode: full press, held until `shutterUp()`.
    /// In a continuous drive mode the camera keeps shooting while the finger stays down.
    func shutterDown() {
        guard let s = session, captureMode == .photo, pressTask == nil else { return }
        shutterHeld = true
        pressTask = Task { await s.pressShutter() }
    }

    func shutterUp() {
        guard let s = session, let press = pressTask else { return }
        Task {
            _ = await press.value
            await s.releaseShutter()
            pressTask = nil
            shutterHeld = false
        }
    }

    /// Main button in video mode: starts or stops a live view recording.
    func shutter() async {
        guard let s = session else { return }
        switch captureMode {
        case .photo:
            await s.shoot()
        case .video:
            if !s.isLiveViewOn && !isRecording {
                await s.startLiveView()
                // Wait for the first frame so the recorder knows the size.
                for _ in 0..<30 where liveImage == nil {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
            await toggleRecording()
        }
    }
}
