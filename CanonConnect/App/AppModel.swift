import Foundation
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

enum AppTab: Hashable {
    case capture, gallery, card, styles, connect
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
@MainActor
final class AppModel: ObservableObject {
    @Published var status = "Chưa kết nối"
    @Published private(set) var session: CanonEOSSession?
    @Published private(set) var liveImage: CGImage?
    @Published var previewLook = true
    @Published var grid: GridStyle = .thirds
    @Published var tapAction: TapAction = .focus
    @Published private(set) var isRecording = false
    @Published private(set) var recordingStartedAt: Date?
    @Published var selectedTab: AppTab = .capture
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
    /// Shooting info drawn on top of live view (the panel below already shows it).
    @Published var showInfoOverlay = UserDefaults.standard.bool(forKey: "ui.showInfoOverlay") {
        didSet { UserDefaults.standard.set(showInfoOverlay, forKey: "ui.showInfoOverlay") }
    }

    /// Camera address on Wi-Fi (EOS Utility mode). Remembered between launches.
    @Published var wifiHost = UserDefaults.standard.string(forKey: "wifi.host") ?? ""
    @Published private(set) var wifiBusy = false
    /// "12/253" while the subnet is being searched.
    @Published private(set) var wifiProgress: String?
    /// Show the camera's own electronic level on live view, when the camera sends it.
    @Published var showCameraLevel = UserDefaults.standard.object(forKey: "ui.showCameraLevel") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showCameraLevel, forKey: "ui.showCameraLevel") }
    }

    var isWiFi: Bool { session?.transport.kind == .wifi }

    let looks = LookStore()
    let card = CardBrowser()
    lazy var captures = CaptureCoordinator(looks: looks)

    private let usb = USBCameraLink()
    private let recorder = LiveViewRecorder()
    private let ciContext = CIContext()
    private var batteryTask: Task<Void, Never>?
    private var pressTask: Task<Bool, Never>?

    init() {
        usb.onStatus = { [weak self] text in Task { @MainActor in self?.status = text } }
        usb.onCameraReady = { [weak self] cam in Task { @MainActor in await self?.cameraReady(cam) } }
        usb.onCameraGone = { [weak self] in
            Task { @MainActor in
                guard let self, !self.isWiFi else { return }
                self.disconnect(message: "Đã rút cáp")
            }
        }
        usb.onCatalogChanged = { [weak self] _ in Task { @MainActor in self?.card.refresh() } }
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
            status = "Điện thoại chưa vào Wi-Fi. Vào Cài đặt > Wi-Fi, chọn mạng của máy ảnh rồi thử lại."
            return
        }
        wifiBusy = true
        status = "Đang tìm máy ảnh trên mạng \(ip)…"
        DebugLog.note("Wi-Fi: phone is \(ip), searching")
        let saved = wifiHost.isEmpty ? nil : wifiHost
        let found = await WiFiFinder.find(near: ip, preferring: saved) { done, total in
            Task { @MainActor [weak self] in self?.wifiProgress = "\(done)/\(total)" }
        }
        wifiProgress = nil
        wifiBusy = false
        guard let found else {
            status = "Không thấy máy ảnh. Kiểm tra máy ảnh đang ở màn hình chờ kết nối EOS Utility và điện thoại đã vào đúng Wi-Fi."
            return
        }
        wifiHost = found.host
        await connectWiFi()
    }

    /// Connects to `wifiHost`: discovery first (the camera ignores a bare PTP/IP request), then pairing.
    func connectWiFi() async {
        let host = wifiHost.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !wifiBusy else { return }
        if session != nil { disconnect() }
        UserDefaults.standard.set(host, forKey: "wifi.host")
        wifiBusy = true
        defer { wifiBusy = false }
        let t = PTPIPTransport(host: host)
        status = "Đang hỏi máy ảnh ở \(host)…"
        do {
            let d = try await t.discover()
            switch d.mode {
            case .eosUtility: break
            case .ccapi:
                status = "Máy ảnh ở \(host) đang bật CCAPI, không phải EOS Utility. Vẫn thử kết nối…"
            case .other:
                status = "Máy ảnh ở \(host) chưa ở chế độ Remote control (EOS Utility). Vẫn thử kết nối…"
            }
        } catch {
            // Some bodies may not answer the description request; the pairing step still decides.
            DebugLog.note("Wi-Fi: discovery failed: \(error)")
        }
        status = "Nếu máy ảnh hỏi ghép đôi, bấm OK trên máy ảnh (chờ tối đa 60 giây)…"
        do {
            try await t.connect(pairingWait: 60)
        } catch {
            t.close()
            DebugLog.note("Wi-Fi: connect failed: \(error)")
            status = "Kết nối Wi-Fi không thành công: \(error.localizedDescription)"
            return
        }
        card.detach()
        await begin(with: t)
    }

    /// Forgets this phone's pairing identity so the camera asks again on the next connection.
    func forgetWiFiPairing() {
        PTPIPTransport.resetIdentity()
        status = "Đã quên ghép đôi. Lần kết nối sau máy ảnh sẽ hỏi lại; nên xoá thiết bị cũ trong menu Wi-Fi của máy ảnh."
    }

    private func cameraReady(_ cam: ICCameraDevice) async {
        if isWiFi { disconnect(message: "Chuyển sang cáp USB-C") }
        card.attach(cam)
        await begin(with: USBPTPTransport(camera: cam))
    }

    private func begin(with transport: PTPTransport) async {
        let s = CanonEOSSession(transport: transport)
        s.onLiveFrame = { [weak self] frame in self?.handleFrame(frame) }
        captures.attach(s)
        session = s
        status = "Đã kết nối \(transport.displayName) qua \(transport.kind.rawValue)"
        _ = await PhotoSaver.ensureAccess()
        await s.start()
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

    func disconnect(message: String = "Đã ngắt kết nối") {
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

    private func handleFrame(_ frame: CGImage) {
        var image = CIImage(cgImage: frame)
        if previewLook { image = looks.apply(image) }
        if isRecording { recorder.append(image) }
        liveImage = ciContext.createCGImage(image, from: image.extent) ?? frame
    }

    func toggleRecording() async {
        if isRecording {
            isRecording = false
            recordingStartedAt = nil
            if let url = await recorder.finish() {
                try? await PhotoSaver.saveVideo(at: url)
                status = "Đã lưu video live view vào Ảnh"
            }
        } else {
            guard let frame = liveImage else {
                status = "Bật live view trước khi quay"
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
                status = "Không quay được: \(error.localizedDescription)"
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

    /// AF button: focus where the last AF box was, or in the middle.
    func autofocusNow() async {
        guard let s = session else { return }
        let point = focusMark?.point ?? CGPoint(x: 0.5, y: 0.5)
        let mark = FocusMark(point: point, state: .focusing)
        focusMark = mark
        let ok = await s.autofocus()
        guard focusMark?.id == mark.id else { return }
        focusMark?.state = ok ? .focused : .failed
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        if focusMark?.id == mark.id { focusMark = nil }
    }

    private func focus(_ s: CanonEOSSession, at point: CGPoint) async {
        let mark = FocusMark(point: point, state: .focusing)
        focusMark = mark
        let ok = await s.focus(at: point)
        guard focusMark?.id == mark.id else { return }
        focusMark?.state = ok ? .focused : .failed
        try? await Task.sleep(nanoseconds: 2_500_000_000)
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
