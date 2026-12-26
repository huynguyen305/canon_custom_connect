import Foundation
import ImageCaptureCore
import EOSCore

/// PTP pass-through over USB using ImageCaptureCore (iOS 13+).
/// Untested against a real EOS RP: written from Apple's API reference.
final class USBPTPTransport: PTPTransport {
    let camera: ICCameraDevice
    let kind: TransportKind = .usb
    private let lock = AsyncLock()
    private var transactionID: UInt32 = 0

    init(camera: ICCameraDevice) {
        self.camera = camera
    }

    var displayName: String { camera.name ?? "Canon EOS" }

    /// Battery level reported by ImageCaptureCore (0...100), when the camera provides one.
    var batteryLevel: Int? {
        camera.batteryLevelAvailable ? Int(camera.batteryLevel) : nil
    }

    func execute(_ op: PTPOperation, sending: Data?) async throws -> (response: PTPResponse, data: Data) {
        await lock.lock()
        do {
            let result = try await send(op, sending: sending)
            await lock.unlock()
            return result
        } catch {
            await lock.unlock()
            throw error
        }
    }

    private func send(_ op: PTPOperation, sending: Data?) async throws -> (response: PTPResponse, data: Data) {
        transactionID &+= 1
        let command = PTPContainer.command(op, transactionID: transactionID)
        let cam = camera
        return try await withCheckedThrowingContinuation { cont in
            cam.requestSendPTPCommand(command, outData: sending) { data, responseData, error in
                if let error = error {
                    DebugLog.note("op \(DebugLog.hex(op.code)) params \(op.params.map { DebugLog.hex($0) }.joined(separator: ",")) failed: \(error.localizedDescription)")
                    cont.resume(throwing: error)
                    return
                }
                guard let response = PTPContainer.parseResponse(responseData) else {
                    DebugLog.note("op \(DebugLog.hex(op.code)) bad response: \(DebugLog.bytes(responseData))")
                    cont.resume(throwing: TransportError.badResponse)
                    return
                }
                if !DebugLog.isNoisy(op.code) || !response.isOK {
                    DebugLog.note("op \(DebugLog.hex(op.code)) params \(op.params.map { DebugLog.hex($0) }.joined(separator: ",")) -> \(DebugLog.hex(response.code)), \(data.count) bytes")
                }
                cont.resume(returning: (response, PTPContainer.stripDataHeader(data, expectedCode: op.code)))
            }
        }
    }

    func close() {
        camera.requestCloseSession()
    }
}

/// Finds cameras on the USB port and opens a session. Delegate callbacks are forwarded
/// to closures so the SwiftUI model can stay on the main actor.
final class USBCameraLink: NSObject, ICDeviceBrowserDelegate, ICCameraDeviceDelegate {
    private let browser = ICDeviceBrowser()
    private(set) var camera: ICCameraDevice?

    var onStatus: ((String) -> Void)?
    var onCameraReady: ((ICCameraDevice) -> Void)?
    var onCameraGone: (() -> Void)?
    var onCatalogChanged: ((ICCameraDevice) -> Void)?
    var onPTPEvent: ((Data) -> Void)?

    override init() {
        super.init()
        browser.delegate = self
    }

    private var browsing = false

    /// Starts watching the USB port. Called once at launch, so plugging the camera in connects
    /// it without a tap. Calling again reopens the session with a camera that is still plugged in
    /// (after the user disconnected in the app).
    func start() {
        if browsing {
            if let cam = camera { cam.requestOpenSession() }
            return
        }
        browsing = true
        onStatus?(tr("Đang xin quyền truy cập máy ảnh qua USB…"))
        browser.requestControlAuthorization { [weak self] status in
            guard let self else { return }
            if status != .authorized {
                self.onStatus?(tr("Chưa được cấp quyền điều khiển máy ảnh. Mở Cài đặt > Quyền riêng tư để bật."))
            }
            self.browser.requestContentsAuthorization { _ in
                DispatchQueue.main.async {
                    self.browser.start()
                    self.onStatus?(tr("Cắm cáp USB-C vào máy ảnh và bật máy."))
                }
            }
        }
    }

    func stop() {
        browser.stop()
        browsing = false
        camera?.requestCloseSession()
        camera = nil
    }

    // MARK: ICDeviceBrowserDelegate

    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        guard let cam = device as? ICCameraDevice else { return }
        camera = cam
        cam.delegate = self
        onStatus?(tr("Đã thấy %@, đang mở phiên…", "\(cam.name ?? tr("máy ảnh"))"))
        cam.requestOpenSession()
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        if device === camera {
            camera = nil
            onCameraGone?()
        }
    }

    // MARK: ICDeviceDelegate

    func didRemove(_ device: ICDevice) {
        if device === camera {
            camera = nil
            onCameraGone?()
        }
    }

    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        if let error = error {
            onStatus?(tr("Không mở được phiên: %@", "\(error.localizedDescription)"))
            return
        }
        if let cam = device as? ICCameraDevice {
            onCameraReady?(cam)
        }
    }

    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {}

    // MARK: ICCameraDeviceDelegate

    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        onCatalogChanged?(camera)
    }

    func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {
        onCatalogChanged?(camera)
    }

    func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) {}

    func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) {}

    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}

    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}

    func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {
        onPTPEvent?(eventData)
    }

    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        onCatalogChanged?(device)
    }

    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}

    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}
}
