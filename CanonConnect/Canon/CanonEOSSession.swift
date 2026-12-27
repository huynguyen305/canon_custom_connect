import Foundation
import CoreGraphics
import ImageIO
import QuartzCore
import EOSCore

/// Canon EOS remote-control session on top of any PTP transport.
///
/// Sequence follows what libgphoto2 does for EOS bodies: SetRemoteMode(1), SetEventMode(1),
/// then poll GetEvent. Values and offsets are from libgphoto2 and are not yet verified on an RP.
/// A camera AF frame mapped onto the live view picture (0...1).
struct AFFrameOnScreen: Equatable {
    var rect: CGRect
    var focused: Bool
}

@MainActor
final class CanonEOSSession: ObservableObject {
    let transport: PTPTransport

    @Published private(set) var values: [CanonProp: UInt32] = [:]
    @Published private(set) var allowed: [CanonProp: [UInt32]] = [:]
    @Published private(set) var isLiveViewOn = false
    /// Last camera problem, shown as a short message on live view. Clears itself after 4 s so an
    /// old error never sits over the picture.
    @Published private(set) var lastError: String? {
        didSet {
            guard let msg = lastError else { return }
            DebugLog.note("Shown to user: \(msg)")
            errorClear?.cancel()
            errorClear = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled, self?.lastError == msg else { return }
                self?.lastError = nil
            }
        }
    }
    private var errorClear: Task<Void, Never>?
    @Published private(set) var destination: CanonCaptureDestination = .card
    /// Camera battery in percent. From Canon's BatteryPower level code when the camera sends it
    /// (coarse: 25/50/75/100), otherwise from ImageCaptureCore.
    @Published var batteryPercent: Int?
    /// True when the battery value is one of Canon's coarse steps, so the UI shows bars only.
    /// The camera's own electronic level, when its live view data carries one (record 0x10).
    @Published private(set) var cameraLevel: CameraLevel?
    /// The camera's own AF frames, 0...1 on the live view picture (block 0x08). Empty when it
    /// sent none with the latest picture. Whole-AF-area frames are left out.
    @Published private(set) var afFrames: [AFFrameOnScreen] = []
    /// Sensor size from live view block 0x0e; touch AF coordinates are in these pixels.
    private(set) var sensorSize: (width: UInt32, height: UInt32) = (6240, 4160)
    @Published private(set) var batteryIsCoarse = false
    /// Where live view is shown: phone, camera screen, or both.
    @Published private(set) var liveOutput: CanonEVFOutput = .host
    /// Live view frame size and frames per second, measured on the phone.
    @Published private(set) var liveSize: CGSize = .zero
    @Published private(set) var liveFPS: Double = 0
    /// Set when the camera screen isn't showing: events are polled less often to save power.
    var idle = false
    private var lastFPSUpdate: CFTimeInterval = 0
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
    /// Over Wi-Fi the RP gave no frames with live view sent to both screens.
    private var wifiBothFailed = false
    /// Bumped on every start and stop. A live view loop runs only while its own number is current:
    /// in 0.5.5 two starts raced, the older loop was orphaned and kept asking for frames after
    /// live view moved to the camera screen, which made the camera show BUSY and refuse its own
    /// buttons (log of 2026-12-19, 16:23).
    private var liveGeneration = 0
    private var liveStarting = false
    private var wifiOutput: CanonEVFOutput { liveOutput == .both && !wifiBothFailed ? .both : .host }
    /// Groundglass sends three parameters over PTP/IP; USB keeps the one that works there.
    private var viewFinderParams: [UInt32] { transport.kind == .wifi ? [0x0020_0000, 0, 0] : [0x0020_0000] }

    /// Sets a property, trying again while the camera answers busy (0x2019).
    func setRetrying(_ prop: CanonProp, _ value: UInt32) async {
        for attempt in 0..<6 {
            guard let r = try? await transport.execute(
                PTPOperation(CanonOp.setDevicePropValueEx), sending: CanonPayload.setProperty(prop.rawValue, value: value))
            else { return }
            if r.response.isOK { values[prop] = value; return }
            DebugLog.note("Set \(prop) = \(value) -> \(DebugLog.hex(r.response.code)) (try \(attempt + 1))")
            guard r.response.code == 0x2019 else { return }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    /// Bumped on every change to a setting, whether the app or the camera made it, so the newest
    /// change wins: an app command still waiting on a busy camera gives up once a newer change
    /// to the same setting has come in.
    private var changeStamp: [CanonProp: Int] = [:]

    /// A setting the user changed on the camera itself, for a short notice in the app.
    struct CameraChange: Equatable {
        let id = UUID()
        let prop: CanonProp
        let value: UInt32
    }
    @Published private(set) var cameraChange: CameraChange?
    private static let announced: Set<CanonProp> = [.shutterSpeed, .aperture, .iso, .exposureCompensation, .focusMode,
                                                    .afMethod, .driveMode, .whiteBalance, .meteringMode, .pictureStyle]
    private var lastChunkLog: [UInt32: (Date, Data)] = [:]
    private var frameTimes: [CFTimeInterval] = []

    init(transport: PTPTransport) {
        self.transport = transport
        // Over Wi-Fi the link is better spent on photos: live view starts on the camera's own
        // screen and moves to the phone only when the user picks Phone.
        if transport.kind == .wifi { liveOutput = .camera }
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
                let interval: UInt64 = slow ? 1_000_000_000 : (self.idle && !self.isLiveViewOn ? 1_000_000_000 : 200_000_000)
                try? await Task.sleep(nanoseconds: interval)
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
        var changed: [CameraChange] = []
        var modeChange: CameraChange?
        for record in records {
            DebugLog.note("\(String(describing: record))")
            // The echo of an app command carries the value already shown, so it isn't a change.
            if isReady, case let .propertyChanged(raw, value) = record, let p = CanonProp(rawValue: raw),
               let old = values[p], old != value {
                if p == .autoExposureModeDial || p == .autoExposureMode {
                    modeChange = CameraChange(prop: p, value: value)
                } else if Self.announced.contains(p), !options(for: p).isEmpty {
                    changed.append(CameraChange(prop: p, value: value))
                }
            }
            handle(record)
        }
        // Turning the mode dial changes several settings at once: name only the mode.
        if let c = modeChange ?? changed.last { cameraChange = c }
    }

    private func handle(_ record: CanonEventRecord) {
        switch record {
        case let .propertyChanged(prop, value):
            if let p = CanonProp(rawValue: prop) {
                if values[p] != value { changeStamp[p, default: 0] += 1 }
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
            lastError = tr("Máy ảnh sắp tự tắt. Chạm nút chụp nửa chừng để giữ máy thức.")
        default:
            break
        }
    }

    // MARK: Settings

    /// Sets a property. The camera answers busy (0x2019) while AF or a shot is running, which
    /// the 2026-12-19 log showed for changes made from the dial: those are tried again for about
    /// a second before the user hears about it.
    func set(_ prop: CanonProp, _ value: UInt32) async {
        changeStamp[prop, default: 0] += 1
        let stamp = changeStamp[prop]
        for attempt in 0..<6 {
            guard changeStamp[prop] == stamp else {
                DebugLog.note("Set \(prop) = \(value) dropped: a newer change came in")
                return
            }
            do {
                let (resp, _) = try await transport.execute(
                    PTPOperation(CanonOp.setDevicePropValueEx), sending: CanonPayload.setProperty(prop.rawValue, value: value))
                if resp.isOK { values[prop] = value; return }
                guard resp.code == 0x2019, attempt < 5 else {
                    DebugLog.note("Set \(prop) = \(value) -> \(DebugLog.hex(resp.code))")
                    lastError = resp.code == 0x2019
                        ? tr("Máy ảnh đang bận, chưa đổi được. Thử lại sau giây lát.")
                        : tr("Máy ảnh không nhận giá trị này ở chế độ hiện tại.")
                    return
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            } catch {
                lastError = error.localizedDescription
                return
            }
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

    /// Focuses and reports whether the camera holds focus, from its own AF frames (live view
    /// block 0x08, status 17 or 18) rather than the command's answer, which is always OK.
    /// Uses a half press with AF, as since v0.1. 0.5.4 to 0.5.6 used DoAf / AfCancel
    /// (0x9154 / 0x9160) instead; on the RP that left the camera's own AF and metering buttons
    /// answering BUSY until the cable was pulled (Huy, 2026-12-19), so it is not used any more.
    @discardableResult
    func autofocus() async -> Bool {
        let started = Date()
        afResult = nil
        do {
            let (resp, _) = try await transport.execute(
                PTPOperation(CanonOp.remoteReleaseOn, [CanonRelease.halfPress, CanonRelease.withAF]), sending: nil)
            DebugLog.note("AF half press -> \(DebugLog.hex(resp.code))")
            guard resp.isOK else {
                _ = try? await transport.run(CanonOp.remoteReleaseOff, [CanonRelease.halfPress])
                return false
            }
        } catch {
            lastError = error.localizedDescription
            return false
        }
        // Hold the half press until the camera says: focus held (green) or AF stopped without it.
        // Without live view frames there is nothing to judge by, so wait briefly as before.
        var focused = false
        let deadline = Date().addingTimeInterval(isLiveViewOn ? 2.0 : 0.35)
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
            if let r = afResult { focused = r; break }
        }
        // Always release, even when the wait was cut short, so the camera never stays half pressed.
        _ = try? await transport.run(CanonOp.remoteReleaseOff, [CanonRelease.halfPress])
        if !isLiveViewOn { focused = true }
        DebugLog.note("AF \(focused ? "focused" : "not focused") in \(String(format: "%.2f", Date().timeIntervalSince(started))) s")
        return focused
    }

    /// Moves the AF point to a tapped spot (0...1 in both axes, origin top-left), then focuses.
    /// Coordinates go in sensor pixels as [3, x, y]; older bodies that refuse that get [x, y].
    func focus(at point: CGPoint) async -> Bool {
        let (x, y) = TouchAF.sensorPoint(normalizedX: Double(point.x), y: Double(point.y), sensor: sensorSize)
        var moved = false
        for params in [[3, x, y], [x, y]] {
            guard let r = try? await transport.execute(PTPOperation(CanonOp.touchAfPosition, params), sending: nil) else { break }
            DebugLog.note("TouchAF \(params.map { String($0) }.joined(separator: ",")) -> \(DebugLog.hex(r.response.code))")
            if r.response.isOK { moved = true; break }
        }
        if !moved { DebugLog.note("TouchAF refused; focusing at the current AF point") }
        return await autofocus()
    }

    /// Set by the live view loop while `autofocus()` waits: true once a frame holds focus,
    /// false when the camera stopped AF without it.
    private var afResult: Bool?
    private var afWasActive = false

    private func takeAF(from data: Data) {
        if let size = LiveViewFrame.sensorSize(data) { sensorSize = size }
        if let frames = LiveViewFrame.afFrames(data) {
            let w = Double(sensorSize.width), h = Double(sensorSize.height)
            let onScreen = CameraAFFrame.visible(frames).map {
                AFFrameOnScreen(rect: CGRect(x: Double($0.x) / w, y: Double($0.y) / h,
                                             width: Double($0.width) / w, height: Double($0.height) / h),
                                focused: $0.isFocused)
            }
            if onScreen != afFrames { afFrames = onScreen }
            if frames.contains(where: { $0.isFocused }) { afResult = true }
        }
        if let active = LiveViewFrame.afActive(data) {
            if afWasActive, !active, afResult == nil { afResult = false }
            afWasActive = active
        }
    }

    // MARK: Live view

    /// Chooses where live view appears. `.camera` stops streaming to the phone; `.both` keeps the
    /// camera's own screen on so its buttons and menus can be used while the phone shows live view.
    func setLiveOutput(_ output: CanonEVFOutput) async {
        liveOutput = output
        DebugLog.note("Live view output -> \(output)")
        if output == .camera {
            if isLiveViewOn {
                await stopLiveView()
            } else if values[.evfOutputDevice] != CanonEVFOutput.camera.rawValue {
                await set(.evfOutputDevice, CanonEVFOutput.camera.rawValue)
            }
        } else if isLiveViewOn {
            await set(.evfOutputDevice, output.rawValue)
        } else {
            await startLiveView()
        }
    }

    func startLiveView() async {
        guard !isLiveViewOn, !liveStarting, liveOutput != .camera else { return }
        liveStarting = true
        defer { liveStarting = false }
        // Wait for start() (up to 20 s): commands sent before remote mode is set are refused.
        for _ in 0..<200 where !isReady { try? await Task.sleep(nanoseconds: 100_000_000) }
        guard !isLiveViewOn else { return }
        if transport.kind == .wifi {
            // As EOS Utility and Groundglass do over Wi-Fi: no InitiateViewfinder (the RP answers
            // 0x2003), EVF mode 1 always (it was refused as busy once and live view never came),
            // then output. The RP over Wi-Fi gave no frames with output 3 (both) in the 2026-12-19 log.
            await setRetrying(.evfMode, 1)
            await setRetrying(.evfOutputDevice, wifiOutput.rawValue)
        } else {
            if let r = try? await transport.execute(PTPOperation(CanonOp.initiateViewfinder), sending: nil),
               !r.response.isOK {
                DebugLog.note("InitiateViewfinder -> \(DebugLog.hex(r.response.code))")
            }
            await set(.evfOutputDevice, liveOutput.rawValue)
        }
        // Ask for the electronic level so live view data carries record 0x10. Best effort:
        // some bodies send it anyway, some refuse the request.
        if let r = try? await transport.execute(PTPOperation(CanonOp.setRequestRollingPitchingLevel, [1]), sending: nil) {
            DebugLog.note("RequestRollingPitchingLevel 1 -> \(DebugLog.hex(r.response.code))")
        }
        guard liveOutput != .camera else { return }
        isLiveViewOn = true
        liveGeneration += 1
        let generation = liveGeneration
        liveTask?.cancel()
        liveTask = Task { [weak self] in
            var misses = 0
            var rearmed = 0
            var loggedCode: UInt16?
            var warned = false
            while !Task.isCancelled {
                guard let self, self.liveGeneration == generation, self.liveOutput != .camera else { return }
                if self.transport.kind == .wifi, TransferActivity.active > 0 {
                    // Photos first: live view waits while a photo is coming over Wi-Fi.
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    continue
                }
                do {
                    let (resp, data) = try await self.transport.execute(
                        PTPOperation(CanonOp.getViewFinderData, self.viewFinderParams), sending: nil)
                    if !resp.isOK, resp.code != loggedCode {
                        loggedCode = resp.code
                        DebugLog.note("Live view frame refused: \(DebugLog.hex(resp.code))")
                    }
                    if resp.isOK {
                        self.logExtraChunks(data)
                        let level = LiveViewFrame.level(data)
                        if level != self.cameraLevel { self.cameraLevel = level }
                        self.takeAF(from: data)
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
                if misses % 100 == 50, rearmed < 3 {
                    rearmed += 1
                    if self.transport.kind == .wifi {
                        if self.liveOutput == .both, !self.wifiBothFailed {
                            // Over Wi-Fi the RP may only stream to the phone: stop asking for both.
                            self.wifiBothFailed = true
                            self.lastError = tr("Qua Wi-Fi máy ảnh chỉ gửi live view về điện thoại, màn hình máy ảnh sẽ tắt.")
                        }
                        DebugLog.note("Live view: no frame, re-sending EVF mode and output \(self.wifiOutput) (try \(rearmed))")
                        await self.setRetrying(.evfMode, 1)
                        await self.setRetrying(.evfOutputDevice, self.wifiOutput.rawValue)
                    } else {
                        DebugLog.note("Live view: no frame, re-sending output \(self.liveOutput) (try \(rearmed))")
                        _ = try? await self.transport.run(CanonOp.initiateViewfinder)
                        await self.set(.evfOutputDevice, self.liveOutput.rawValue)
                    }
                }
                if misses > 100, !warned {
                    // Once per start: repeating it every few seconds only covers the picture.
                    warned = true
                    self.lastError = tr("Live view không có hình. Thử tắt rồi bật lại.")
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
        // Twice a second is enough for the frame-rate readout (it redraws the views showing it).
        if frameTimes.count > 1, let first = frameTimes.first, now - lastFPSUpdate > 0.5 {
            lastFPSUpdate = now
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
    func setZoom(_ next: UInt32) async {
        guard next != zoom else { return }
        // The RP answered busy (0x2019) while AF was still running in the 2026-12-19 log.
        for attempt in 0..<5 {
            guard let r = try? await transport.execute(PTPOperation(CanonOp.zoom, [next]), sending: nil) else { return }
            DebugLog.note("Zoom \(next) -> \(DebugLog.hex(r.response.code))")
            if r.response.isOK { zoom = next; return }
            guard r.response.code == 0x2019, attempt < 4 else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    func stopLiveView() async {
        liveGeneration += 1
        liveTask?.cancel()
        liveTask = nil
        isLiveViewOn = false
        liveFPS = 0
        zoom = 1
        frameTimes.removeAll()
        cameraLevel = nil
        afFrames = []
        _ = try? await transport.execute(PTPOperation(CanonOp.setRequestRollingPitchingLevel, [0]), sending: nil)
        await set(.evfOutputDevice, CanonEVFOutput.camera.rawValue)
        if transport.kind != .wifi { _ = try? await transport.run(CanonOp.terminateViewfinder) }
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
        return trLabel(prop: prop, value: v)
    }
}


/// Photo downloads in progress (new shots, card imports, full-size previews). Over Wi-Fi live
/// view pauses while any run, so the link's bandwidth goes to the photos.
@MainActor
enum TransferActivity {
    static var active = 0

    static func run<T>(_ body: () async -> T) async -> T {
        active += 1
        defer { active -= 1 }
        return await body()
    }
}
