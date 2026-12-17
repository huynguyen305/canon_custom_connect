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
    @Published var wifiHost = UserDefaults.standard.string(forKey: "wifi.host") ?? "192.168.1.2"
    @Published var selectedTab: AppTab = .capture
    @Published var captureMode: CaptureMode = .photo
    @Published private(set) var focusMark: FocusMark?
    @Published private(set) var wifiScanning = false

    let looks = LookStore()
    let card = CardBrowser()
    let bluetooth = CanonBLEScanner()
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

    /// Probes the phone's Wi-Fi subnet for something listening on PTP/IP (TCP 15740),
    /// then connects to the first hit. Works when the phone has joined the camera's own network.
    func findCameraOnWiFi() async {
        guard !wifiScanning else { return }
        guard let ip = WiFiScanner.localIPv4() else {
            status = "iPhone chưa vào mạng Wi-Fi nào. Vào Cài đặt > Wi-Fi, chọn mạng của máy ảnh trước."
            return
        }
        wifiScanning = true
        status = "Đang tìm máy ảnh trong mạng \(ip)…"
        let found = await WiFiScanner.findPTPIPHost(near: ip)
        wifiScanning = false
        guard let host = found else {
            status = "Không thấy máy ảnh nào mở cổng 15740 trong mạng này. Kiểm tra máy ảnh đang ở màn hình chờ kết nối EOS Utility."
            return
        }
        wifiHost = host
        await connectWiFi()
    }

    func connectWiFi() async {
        UserDefaults.standard.set(wifiHost, forKey: "wifi.host")
        status = "Đang kết nối Wi-Fi tới \(wifiHost)… Nếu máy ảnh hỏi ghép đôi, bấm OK trên máy."
        let t = PTPIPTransport(host: wifiHost)
        do {
            try await t.connect(friendlyName: UIDevice.current.name)
            await begin(with: t)
        } catch {
            status = "Wi-Fi chưa được: \(error.localizedDescription)"
            t.close()
        }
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
