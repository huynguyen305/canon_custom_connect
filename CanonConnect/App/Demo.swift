import UIKit
import EOSCore

/// Stand-in for the EOS RP used only on this test branch.
final class FakeCamera: PTPTransport {
    let displayName = "Canon EOS RP", kind = TransportKind.usb
    private var queue = Data()
    private var frame = Data()
    static var log: [String] = []
    private func u32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    func event(_ p: CanonProp, _ v: UInt32) { queue += u32(16) + u32(0xC189) + u32(p.rawValue) + u32(v) }
    private func list(_ p: CanonProp, _ v: [UInt32]) {
        queue += u32(UInt32(20 + v.count * 4)) + u32(0xC18A) + u32(p.rawValue) + u32(3) + u32(UInt32(v.count))
        v.forEach { queue += u32($0) }
    }
    init() {
        let start: [(CanonProp, UInt32)] = [(.shutterSpeed, 0x68), (.aperture, 0x28), (.iso, 0x68), (.exposureCompensation, 0), (.focusMode, 1),
            (.afMethod, 2), (.driveMode, 4), (.whiteBalance, 0), (.meteringMode, 3), (.pictureStyle, 0x87), (.availableShots, 1204), (.batteryPower, 4), (.autoPowerOff, 180)]
        start.forEach { event($0.0, $0.1) }
        list(.shutterSpeed, [0x48,0x50,0x58,0x60,0x63,0x65,0x68,0x6b,0x6d,0x70,0x73,0x75,0x78,0x7b,0x7d,0x80,0x88,0x90,0x98])
        list(.aperture, [0x28,0x2b,0x2d,0x30,0x33,0x35,0x38,0x3b,0x3d,0x40,0x48])
        list(.iso, [0,0x48,0x50,0x58,0x60,0x68,0x70,0x78,0x80,0x88])
        list(.exposureCompensation, [0xE8,0xEB,0xED,0xF0,0xF3,0xF5,0xF8,0xFB,0xFD,0,3,5,8,0x0B,0x0D,0x10,0x13,0x15,0x18])
        list(.whiteBalance, [0,1,8,2,3,4]); list(.meteringMode, [1,3,4,5]); list(.pictureStyle, [0x87,0x81,0x82,0x83,0x84,0x86])
        let img = SampleScene.make(width: 960, height: 640)!
        let j = UIImage(cgImage: img).jpegData(compressionQuality: 0.8)!
        frame = u32(UInt32(j.count + 8)) + u32(1) + j
    }
    func execute(_ op: PTPOperation, sending: Data?) async throws -> (response: PTPResponse, data: Data) {
        await MainActor.run {
            if op.code == CanonOp.getEvent { let d = queue; queue = Data(); return (PTPResponse(code: 0x2001), d) }
            if op.code == CanonOp.getViewFinderData { return (PTPResponse(code: 0x2001), frame) }
            if op.code == CanonOp.remoteReleaseOn { Self.note("press") }
            if op.code == CanonOp.remoteReleaseOff { Self.note("release") }
            if op.code == CanonOp.setDevicePropValueEx, let d = sending { Self.note("set " + d.map { String(format: "%02X", $0) }.joined()) }
            return (PTPResponse(code: 0x2001), Data())
        }
    }
    static func note(_ s: String) {
        let u = "/tmp/shots/camera.log"
        let old = (try? String(contentsOfFile: u, encoding: .utf8)) ?? ""
        try? (old + s + "\n").write(toFile: u, atomically: true, encoding: .utf8)
    }
    func close() {}
}

enum Demo {
    static var env: [String: String] { ProcessInfo.processInfo.environment }
    /// Photos drawn by the app: three takes of one scene, others different.
    @MainActor static func seed() {
        let dir = CaptureCoordinator.folder
        guard env["DEMO_SEED"] != nil, let base = SampleScene.make(width: 2400, height: 1600) else { return }
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: f) }
        let img = UIImage(cgImage: base)
        func put(_ name: String, _ ago: TimeInterval, _ draw: @escaping (CGContext, CGRect) -> Void) {
            let r = CGRect(x: 0, y: 0, width: 2400, height: 1600)
            let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
            let out = UIGraphicsImageRenderer(size: r.size, format: fmt).image { c in img.draw(in: r); draw(c.cgContext, r) }
            let u = dir.appendingPathComponent(name)
            try? out.jpegData(compressionQuality: 0.9)!.write(to: u)
            try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-ago)], ofItemAtPath: u.path)
        }
        put("IMG_0101.JPG", 100) { _, _ in }
        put("IMG_0102.JPG", 98) { c, r in c.setFillColor(UIColor(white: 0, alpha: 0.35).cgColor); c.fill(r) }
        put("IMG_0103.JPG", 96) { c, r in c.setFillColor(UIColor(white: 1, alpha: 0.3).cgColor); c.fill(r) }
        put("IMG_0090.JPG", 90_000) { c, r in c.setFillColor(UIColor.systemTeal.cgColor); c.fillEllipse(in: r.insetBy(dx: 300, dy: 200)) }
        put("IMG_0091.JPG", 95_000) { c, r in c.setFillColor(UIColor.systemOrange.cgColor); c.fill(CGRect(x: 300, y: 300, width: 900, height: 900)) }
        if let raw = env["DEMO_RAW"], FileManager.default.fileExists(atPath: raw) {
            try? FileManager.default.copyItem(atPath: raw, toPath: dir.appendingPathComponent("IMG_0200.CR3").path)
        }
    }
}
