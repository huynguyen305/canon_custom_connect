import Foundation
import CoreGraphics
import ImageIO
import QuartzCore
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
    /// Camera battery in percent. From Canon's BatteryPower level code when the camera sends it
    /// (coarse: 25/50/75/100), otherwise from ImageCaptureCore.
    @Published var batteryPercent: Int?
    /// True when the battery value is one of Canon's coarse steps, so the UI shows bars only.
    /// The camera's own electronic level, when its live view data carries one (record 0x10).
    @Published private(set) var cameraLevel: CameraLevel?
    @Published private(set) var batteryIsCoarse = false
    /// Where live view is shown: phone, camera screen, or both.
    @Published private(set) var liveOutput: CanonEVFOutput = .host
    /// Live view frame size and frames per second, measured on the phone.
    @Published private(set) var liveSize: CGSize = .zero
    @Published private(set) var liveFPS: Double = 0
    /// Live view magnification sent to the camera (1, 5 or 10).
    @Published private(set) var zoom: UInt32 = 1

    /// Called for every new file the camera reports (shot on card, or waiting for the phone).
    var onNewObject: ((CanonObjectRef) -> Void)?
    /// Called with every decoded live view frame (JPEG, roughly 960x640 on the RP).
    var onLiveFrame: ((CGImage) -> Void)?

    private var eventTask: Task<Void, Never>?
    private var liveTask: Task<Void, Never>?
    private var keepAliveTask: Task<Void, Never>?
    private var levelRequested = false
    /// Set once remote mode, event mode and the first event dump are done. Live view waits for
    /// it: over Wi-Fi the RP answers InitiateViewfinder with 0x2003 before remote mode is set.
    private(set) var isReady = false
    /// Over Wi-Fi, poll camera events less often while live view runs so the single command
    /// channel serves more frames. Events still arrive, about once a second.
    var preferFrameRate = true
    private var lastChunkLog: [UInt32: (Date, Data)] = [:]
    private var frameTimes: [CFTimeInterval] = []

    init(transport: PTPTransport) {
        self.transport = transport
    }

    func start() async {
        do {
            if transport.kind == .wifi {
                // EOS Utility sends remote mode 5 over Wi-Fi; some bodies refuse 1 there.
                if (try? await transport.run(CanonOp.setRemoteMode, [5])) == nil {
                    try await transport.run(CanonOp.setRemoteMode, [1])
                }
            } else {
                try await transport.run(CanonOp.setRemoteMode, [1])
            }
            try await transport.run(CanonOp.setEventMode, [1])
            try await pollEvents()
        } catch {
            lastError = error.localizedDescription
        }
        isReady = true
        eventTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                do { try await self.pollEvents() } catch { self.lastError = error.localizedDescription }
                let slow = self.transport.kind == .wifi && self.isLiveViewOn && self.preferFrameRate
                try? await Task.sleep(nanoseconds: slow ? 1_000_000_000 : 200_000_000)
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
            DebugLog.note("GetEvent \(data.count) bytes: \(DebugLog.bytes(data, limit: 256))")
        }
        for record in records {
            DebugLog.note("\(String(describing: record))")
            handle(record)
        }
    }

    private func handle(_ record: CanonEventRecord) {
        switch record {
        case let .propertyChanged(prop, value):
            if let p = CanonProp(rawValue: prop) {
                values[p] = value
                if p == .batteryPower {
                    DebugLog.note("BatteryPower raw=\(value)")
                    if let pct = CanonValues.batteryPercent(fromCanon: value) {
                        batteryPercent = pct
                        batteryIsCoarse = CanonValues.isCoarseBattery(value)
                    }
                }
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

    /// Presses the shutter fully and keeps it pressed, so the camera shoots a burst in a
    /// continuous drive mode. Pair with `releaseShutter()`.
    func pressShutter(autofocus: Bool = true) async -> Bool {
        do {
            let (resp, _) = try await transport.execute(
                PTPOperation(CanonOp.remoteReleaseOn,
                             [CanonRelease.fullPress, autofocus ? CanonRelease.withAF : CanonRelease.withoutAF]),
                sending: nil)
            DebugLog.note("Shutter press -> \(DebugLog.hex(resp.code))")
            return resp.isOK
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func releaseShutter() async {
        do {
            let (resp, _) = try await transport.execute(
                PTPOperation(CanonOp.remoteReleaseOff, [CanonRelease.fullPress]), sending: nil)
            DebugLog.note("Shutter release -> \(DebugLog.hex(resp.code))")
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Half press with AF. Returns true when the camera accepted the half press.
    /// Canon answers a failed AF with a non-OK response code on some bodies; this is logged
    /// so the exact codes can be confirmed on the RP.
    @discardableResult
    func autofocus() async -> Bool {
        do {
            let (resp, _) = try await transport.execute(
                PTPOperation(CanonOp.remoteReleaseOn, [CanonRelease.halfPress, CanonRelease.withAF]), sending: nil)
            DebugLog.note("AF half press -> \(DebugLog.hex(resp.code))")
            // Give the lens time to settle before releasing the half press.
            try? await Task.sleep(nanoseconds: 350_000_000)
            _ = try? await transport.run(CanonOp.remoteReleaseOff, [CanonRelease.halfPress])
            return resp.isOK
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// Moves the AF point to a tapped spot (0...1 in both axes, origin top-left), then focuses.
    func focus(at point: CGPoint) async -> Bool {
        let (x, y) = TouchAF.cameraPoint(normalizedX: Double(point.x), y: Double(point.y))
        if let result = try? await transport.execute(PTPOperation(CanonOp.touchAfPosition, [x, y]), sending: nil) {
            DebugLog.note("TouchAF \(x),\(y) -> \(DebugLog.hex(result.response.code))")
        }
        return await autofocus()
    }

    // MARK: Live view

    /// Chooses where live view appears. `.camera` stops streaming to the phone; `.both` keeps the
    /// camera's own screen on so its buttons and menus can be used while the phone shows live view.
    func setLiveOutput(_ output: CanonEVFOutput) async {
        liveOutput = output
        DebugLog.note("Live view output -> \(output)")
        if output == .camera {
            if isLiveViewOn { await stopLiveView() }
        } else if isLiveViewOn {
            await set(.evfOutputDevice, output.rawValue)
        } else {
            await startLiveView()
        }
    }

    func startLiveView() async {
        guard !isLiveViewOn, liveOutput != .camera else { return }
        // Wait for start() (up to 20 s): commands sent before remote mode is set are refused.
        for _ in 0..<200 where !isReady { try? await Task.sleep(nanoseconds: 100_000_000) }
        guard !isLiveViewOn else { return }
        if let r = try? await transport.execute(PTPOperation(CanonOp.initiateViewfinder), sending: nil),
           !r.response.isOK {
            DebugLog.note("InitiateViewfinder -> \(DebugLog.hex(r.response.code))")
        }
        if transport.kind == .wifi, values[.evfMode] != 1 {
            // EOS Utility turns the EVF mode on before choosing where live view goes.
            await set(.evfMode, 1)
        }
        await set(.evfOutputDevice, liveOutput.rawValue)
        // Ask for the electronic level so live view data carries record 0x10. Best effort:
        // some bodies send it anyway, some refuse the request.
        if let r = try? await transport.execute(PTPOperation(CanonOp.setRequestRollingPitchingLevel, [1]), sending: nil) {
            DebugLog.note("RequestRollingPitchingLevel 1 -> \(DebugLog.hex(r.response.code))")
        }
        isLiveViewOn = true
        liveTask = Task { [weak self] in
            var misses = 0
            var rearmed = 0
            var loggedCode: UInt16?
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    let (resp, data) = try await self.transport.execute(
                        PTPOperation(CanonOp.getViewFinderData, [0x0020_0000]), sending: nil)
                    if !resp.isOK, resp.code != loggedCode {
                        loggedCode = resp.code
                        DebugLog.note("Live view frame refused: \(DebugLog.hex(resp.code))")
                    }
                    if resp.isOK {
                        self.logExtraChunks(data)
                        let level = LiveViewFrame.level(data)
                        if level != self.cameraLevel { self.cameraLevel = level }
                    }
                    let maxPixel = self.transport.kind == .wifi && self.preferFrameRate ? 1024 : 0
                    let jpeg = resp.isOK ? LiveViewFrame.extractJPEG(data) : nil
                    var decoded: CGImage?
                    if let jpeg {
                        decoded = await Task.detached(priority: .userInitiated) { Self.decode(jpeg, maxPixel: maxPixel) }.value
                    }
                    if let image = decoded {
                        misses = 0
                        rearmed = 0
                        self.noteFrame(image)
                        self.onLiveFrame?(image)
                    } else {
                        misses += 1
                        try? await Task.sleep(nanoseconds: 50_000_000)
                    }
                } catch {
                    misses += 1
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
                // No frame for about 1.5 s: ask the camera again to send live view here. Over
                // Wi-Fi the RP sometimes drops the output setting right after connecting.
                if misses == 30, rearmed < 3 {
                    rearmed += 1
                    DebugLog.note("Live view: no frame, re-sending output \(self.liveOutput) (try \(rearmed))")
                    _ = try? await self.transport.run(CanonOp.initiateViewfinder)
                    await self.set(.evfOutputDevice, self.liveOutput.rawValue)
                }
                if misses > 100 {
                    self.lastError = "Live view không có hình. Thử tắt rồi bật lại."
                    misses = 0
                }
            }
        }
    }

    private func noteFrame(_ image: CGImage) {
        let size = CGSize(width: image.width, height: image.height)
        if size != liveSize {
            liveSize = size
            DebugLog.note("Live view frame \(image.width)x\(image.height)")
        }
        let now = CACurrentMediaTime()
        frameTimes.append(now)
        frameTimes.removeAll { now - $0 > 2 }
        if frameTimes.count > 1, let first = frameTimes.first {
            liveFPS = Double(frameTimes.count - 1) / max(now - first, 0.001)
        }
    }

    /// Logs live view records other than the JPEG: once per type, then whenever the bytes change
    /// (at most once a second), so their meaning can be worked out from a shared log.
    private func logExtraChunks(_ payload: Data) {
        for chunk in LiveViewFrame.chunks(payload) where chunk.type != 1 {
            let now = Date()
            if let last = lastChunkLog[chunk.type] {
                guard last.1 != chunk.data, now.timeIntervalSince(last.0) >= 1 else { continue }
            }
            lastChunkLog[chunk.type] = (now, chunk.data)
            DebugLog.note("EVF chunk type \(chunk.type) (\(chunk.data.count) bytes, level \(levelRequested ? "on" : "off")): \(DebugLog.bytes(chunk.data, limit: 48))")
        }
    }

    /// Diagnostic only: asks the camera for its electronic level data for a while and logs every
    /// live view record and event that arrives, so the format can be worked out from a shared log.
    /// Canon has not published this format and libgphoto2 does not decode it.
    func captureLevelSample(seconds: UInt64 = 20) async {
        levelRequested = true
        lastChunkLog.removeAll()
        if let r = try? await transport.execute(PTPOperation(CanonOp.setRequestRollingPitchingLevel, [1]), sending: nil) {
            DebugLog.note("RequestRollingPitchingLevel 1 -> \(DebugLog.hex(r.response.code))")
        }
        try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
        if let r = try? await transport.execute(PTPOperation(CanonOp.setRequestRollingPitchingLevel, [0]), sending: nil) {
            DebugLog.note("RequestRollingPitchingLevel 0 -> \(DebugLog.hex(r.response.code))")
        }
        levelRequested = false
    }

    /// Values offered for a setting: the camera's list, or a fallback when it sent none.
    func options(for prop: CanonProp) -> [UInt32] {
        let list = allowed[prop] ?? []
        return list.isEmpty ? CanonValues.fallbackOptions(prop) : list
    }

    /// Live view magnification for manual focus checks: 1x, 5x, 10x.
    func cycleZoom() async {
        let next: UInt32 = zoom == 1 ? 5 : (zoom == 5 ? 10 : 1)
        if let r = try? await transport.execute(PTPOperation(CanonOp.zoom, [next]), sending: nil) {
            DebugLog.note("Zoom \(next) -> \(DebugLog.hex(r.response.code))")
            if r.response.isOK { zoom = next }
        }
    }

    func stopLiveView() async {
        liveTask?.cancel()
        liveTask = nil
        isLiveViewOn = false
        liveFPS = 0
        zoom = 1
        frameTimes.removeAll()
        cameraLevel = nil
        _ = try? await transport.execute(PTPOperation(CanonOp.setRequestRollingPitchingLevel, [0]), sending: nil)
        await set(.evfOutputDevice, CanonEVFOutput.camera.rawValue)
        _ = try? await transport.run(CanonOp.terminateViewfinder)
    }

    /// Decodes a live view JPEG. With `maxPixel` > 0 the image is decoded at a reduced size,
    /// which costs the phone less work per frame.
    nonisolated static func decode(_ jpeg: Data, maxPixel: Int) -> CGImage? {
        guard maxPixel > 0 else { return decode(jpeg) }
        guard let src = CGImageSourceCreateWithData(jpeg as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                                     kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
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
