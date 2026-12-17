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
    @Published var showLevel = UserDefaults.standard.bool(forKey: "ui.showLevel") {
        didSet {
            UserDefaults.standard.set(showLevel, forKey: "ui.showLevel")
            updateLevel()
        }
    }
    /// Shooting info drawn on top of live view (the panel below already shows it).
    @Published var showInfoOverlay = UserDefaults.standard.bool(forKey: "ui.showInfoOverlay") {
        didSet { UserDefaults.standard.set(showInfoOverlay, forKey: "ui.showInfoOverlay") }
    }

    let looks = LookStore()
    let card = CardBrowser()
    let level = LevelMonitor()
    lazy var captures = CaptureCoordinator(looks: looks)

    private let usb = USBCameraLink()
    private let recorder = LiveViewRecorder()
    private let ciContext = CIContext()
    private var batteryTask: Task<Void, Never>?

    init() {
        usb.onStatus = { [weak self] text in Task { @MainActor in self?.status = text } }
        usb.onCameraReady = { [weak self] cam in Task { @MainActor in await self?.cameraReady(cam) } }
        usb.onCameraGone = { [weak self] in Task { @MainActor in self?.disconnect(message: "Đã rút cáp") } }
        usb.onCatalogChanged = { [weak self] _ in Task { @MainActor in self?.card.refresh() } }
    }

    // MARK: Connection

    func connectUSB() {
        usb.start()
    }

    private func cameraReady(_ cam: ICCameraDevice) async {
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
        updateLevel()
    }

    private func startBatteryPolling(_ s: CanonEOSSession) {
        batteryTask?.cancel()
        guard let usb = s.transport as? USBPTPTransport else { return }
        batteryTask = Task { [weak s] in
            while !Task.isCancelled {
                if let level = usb.batteryLevel { s?.batteryPercent = level }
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

    /// Starts the phone sensors and asks the camera for its level data while the level is shown.
    func updateLevel() {
        if showLevel { level.start() } else { level.stop() }
        if let s = session {
            let on = showLevel
            Task { await s.requestLevel(on) }
        }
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

    /// Main button: takes a photo, or starts/stops a live view recording in video mode.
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
