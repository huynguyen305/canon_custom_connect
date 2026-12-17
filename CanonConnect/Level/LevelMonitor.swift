import Foundation
import CoreMotion
import UIKit
import EOSCore

/// Electronic level from the iPhone's motion sensors. It measures the phone, so it matches the
/// camera when the phone is mounted on the camera (hot shoe or cage mount). Canon's own level data
/// over USB is requested too, but its format is not decoded yet (see CanonEOSSession.requestLevel).
@MainActor
final class LevelMonitor: ObservableObject {
    @Published private(set) var roll: Double = 0
    @Published private(set) var pitch: Double = 0
    @Published private(set) var available = CMMotionManager().isDeviceMotionAvailable

    private let manager = CMMotionManager()
    private var smoothedRoll = 0.0
    private var smoothedPitch = 0.0

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let g = motion?.gravity else { return }
            let a = LevelMath.angles(gx: g.x, gy: g.y, gz: g.z, orientation: Self.orientation())
            // Light smoothing so the bars do not jitter.
            self.smoothedRoll += (a.roll - self.smoothedRoll) * 0.25
            self.smoothedPitch += (a.pitch - self.smoothedPitch) * 0.25
            self.roll = self.smoothedRoll
            self.pitch = self.smoothedPitch
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
    }

    private static func orientation() -> LevelMath.Orientation {
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        switch scene?.interfaceOrientation {
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        case .portraitUpsideDown: return .portraitUpsideDown
        default: return .portrait
        }
    }
}
