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

    let looks = LookStore()
    let card = CardBrowser()
    lazy var captures = CaptureCoordinator(looks: looks)

    private let usb = USBCameraLink()
    private let recorder = LiveViewRecorder()
    private let ciContext = CIContext()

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

    func connectWiFi() async {
        UserDefaults.standard.set(wifiHost, forKey: "wifi.host")
        status = "Đang kết nối Wi-Fi tới \(wifiHost)… (thử nghiệm)"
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
    }

    func disconnect(message: String = "Đã ngắt kết nối") {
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
        case .focus: await s.focus(at: point)
        case .shoot: await s.shoot()
        case .none: break
        }
    }
}
