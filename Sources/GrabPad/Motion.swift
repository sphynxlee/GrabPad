import AppKit
import QuartzCore

/// Drives motion from the display refresh so open, close, paging, and folders
/// stay on the screen's cadence instead of a fixed 16 ms sleep.
final class FrameClock: NSObject {
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private(set) var delta: CFTimeInterval = 1.0 / 60.0
    var onFrame: (() -> Void)?

    func start() {
        guard link == nil else { return }
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        lastTimestamp = 0
        let link = screen.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        onFrame = nil
        lastTimestamp = 0
    }

    @objc private func step(_ link: CADisplayLink) {
        if lastTimestamp > 0 {
            delta = min(1.0 / 30.0, max(1.0 / 240.0, link.timestamp - lastTimestamp))
        }
        lastTimestamp = link.timestamp
        onFrame?()
    }
}

enum Motion {
    /// Critically damped step. Returns true once the value has settled on `target`.
    static func spring(
        value: inout CGFloat,
        velocity: inout CGFloat,
        target: CGFloat,
        delta: CFTimeInterval,
        stiffness: CGFloat = 320
    ) -> Bool {
        let dt = CGFloat(delta)
        let damping = 2 * sqrt(stiffness)
        let force = stiffness * (target - value) - damping * velocity
        velocity += force * dt
        value += velocity * dt
        if abs(target - value) < 0.35 && abs(velocity) < 12 {
            value = target
            velocity = 0
            return true
        }
        return false
    }

    static func easeOut(_ unit: CGFloat) -> CGFloat {
        let u = min(1, max(0, unit))
        return 1 - pow(1 - u, 3)
    }
}
