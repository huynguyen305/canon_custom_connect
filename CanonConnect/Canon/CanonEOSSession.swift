import Foundation
import CoreGraphics
import ImageIO
import EOSCore

/// Canon EOS remote-control session on top of any PTP transport.
///
/// Sequence follows what libgphoto2 does for EOS bodies: SetRemoteMode(1), SetEventMode(1),
/// then poll GetEvent. Values and offsets are from libgphoto2 and are not yet verified on an RP.
@MainActor
final class CanonEOSSession: ObservableObject {
    let transport: PTPTransport

    @Published private(set) var values: [CanonProp: UInt32] = [:]
    @Published private(set) var allowed: [CanonProp: [UInt32]] = [:]
    @Published private(set) var isLiveViewOn = false
    @Published private(set) var lastError: String?
    @Published private(set) var destination: CanonCaptureDestination = .card

    /// Called for every new file the camera reports (shot on card, or waiting for the phone).
    var onNewObject: ((CanonObjectRef) -> Void)?
    /// Called with every decoded live view frame (JPEG, roughly 960x640 on the RP).
    var onLiveFrame: ((CGImage) -> Void)?

    private var eventTask: Task<Void, Never>?
    private var liveTask: Task<Void, Never>?
    private var keepAliveTask: Task<Void, Never>?

    init(transport: PTPTransport) {
        self.transport = transport
    }

    func start() async {
        do {
            try await transport.run(CanonOp.setRemoteMode, [1])
            try await transport.run(CanonOp.setEventMode, [1])
            try await pollEvents()
        } catch {
            lastError = error.localizedDescription
        }
        eventTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                do { try await self.pollEvents() } catch { self.lastError = error.localizedDescription }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        keepAliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard let self else { return }
                _ = try? await self.transport.run(CanonOp.keepDeviceOn)
            }
        }
    }

    func stop() {
        eventTask?.cancel()
        liveTask?.cancel()
        keepAliveTask?.cancel()
        eventTask = nil
        liveTask = nil
        keepAliveTask = nil
        isLiveViewOn = false
    }

    // MARK: Events

    func pollEvents() async throws {
        let data = try await transport.run(CanonOp.getEvent)
        guard !data.isEmpty else { return }
        let records = CanonEventParser.parse(data)
        if records.contains(where: { if case .propertyChanged = $0 { return false }; if case .availableListChanged = $0 { return false }; return true }) {
            DebugLog.events.info("GetEvent \(data.count) bytes: \(DebugLog.bytes(data, limit: 256), privacy: .public)")
        }
        for record in records {
            DebugLog.events.info("\(String(describing: record), privacy: .public)")
            handle(record)
        }
    }

    private func handle(_ record: CanonEventRecord) {
        switch record {
        case let .propertyChanged(prop, value):
            if let p = CanonProp(rawValue: prop) {
                values[p] = value
                if p == .captureDestination, let d = CanonCaptureDestination(rawValue: value) {
                    destination = d
                }
            }
        case let .availableListChanged(prop, list):
            if let p = CanonProp(rawValue: prop) { allowed[p] = list }
        case let .objectAdded(ref), let .requestTransfer(ref):
            onNewObject?(ref)
        case .willSoonShutdown:
            lastError = "Máy ảnh sắp tự tắt. Chạm nút chụp nửa chừng để giữ máy thức."
        default:
            break
        }
    }

    // MARK: Settings

    func set(_ prop: CanonProp, _ value: UInt32) async {
        do {
            try await transport.run(CanonOp.setDevicePropValueEx,
                                    sending: CanonPayload.setProperty(prop.rawValue, value: value))
            values[prop] = value
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Card, phone, or both. For phone capture the camera needs "free space" on the host.
    func setDestination(_ d: CanonCaptureDestination) async {
        await set(.captureDestination, d.rawValue)
        if d != .card {
            // Report ~1 TB free in 4 KB clusters (libgphoto2 uses the same idea).
            _ = try? await transport.run(CanonOp.pcHDDCapacity, [0x0FFF_FFFF, 0x1000, 1])
        }
        destination = d
    }

    // MARK: Shooting

    func shoot(autofocus: Bool = true) async {
        do {
            try await transport.run(CanonOp.remoteReleaseOn,
                                    [CanonRelease.fullPress, autofocus ? CanonRelease.withAF : CanonRelease.withoutAF])
            try await transport.run(CanonOp.remoteReleaseOff, [CanonRelease.fullPress])
        } catch {
            lastError = error.localizedDescription
        }
    }

    func autofocus() async {
        do {
            try await transport.run(CanonOp.remoteReleaseOn, [CanonRelease.halfPress, CanonRelease.withAF])
            try await transport.run(CanonOp.remoteReleaseOff, [CanonRelease.halfPress])
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// EXPERIMENTAL: moves the AF point to a tapped spot (0...1 in both axes) then focuses.
    /// TouchAfPosition parameters are a guess (sensor-relative coordinates scaled to 0...8191).
    func focus(at point: CGPoint) async {
        let x = UInt32(max(0, min(1, point.x)) * 8191)
        let y = UInt32(max(0, min(1, point.y)) * 8191)
        _ = try? await transport.run(CanonOp.touchAfPosition, [x, y])
        await autofocus()
    }

    // MARK: Live view

    func startLiveView() async {
        guard !isLiveViewOn else { return }
        _ = try? await transport.run(CanonOp.initiateViewfinder)
        await set(.evfOutputDevice, CanonEVFOutput.host.rawValue)
        isLiveViewOn = true
        liveTask = Task { [weak self] in
            var misses = 0
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    let (resp, data) = try await self.transport.execute(
                        PTPOperation(CanonOp.getViewFinderData, [0x0020_0000]), sending: nil)
                    if resp.isOK, let jpeg = LiveViewFrame.extractJPEG(data), let image = Self.decode(jpeg) {
                        misses = 0
                        self.onLiveFrame?(image)
                    } else {
                        misses += 1
                        try? await Task.sleep(nanoseconds: 50_000_000)
                    }
                } catch {
                    misses += 1
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
                if misses > 100 {
                    self.lastError = "Live view không có hình. Thử tắt rồi bật lại."
                    misses = 0
                }
            }
        }
    }

    func stopLiveView() async {
        liveTask?.cancel()
        liveTask = nil
        isLiveViewOn = false
        await set(.evfOutputDevice, CanonEVFOutput.camera.rawValue)
        _ = try? await transport.run(CanonOp.terminateViewfinder)
    }

    nonisolated static func decode(_ jpeg: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(jpeg as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    // MARK: Files

    /// Downloads one file. If the camera asked us to pull it, we confirm with TransferComplete.
    func download(_ ref: CanonObjectRef) async throws -> Data {
        let data = try await transport.run(CanonOp.getObject, [ref.handle])
        if ref.requiresTransferComplete {
            _ = try? await transport.run(CanonOp.transferComplete, [ref.handle])
        }
        return data
    }

    func label(_ prop: CanonProp) -> String {
        guard let v = values[prop] else { return "—" }
        return CanonValues.label(prop: prop, value: v)
    }
}
