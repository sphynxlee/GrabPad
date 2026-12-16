import CoreGraphics
import Foundation

public struct RawTouch: Equatable, Sendable {
    public var id: Int32
    public var state: Int32
    public var x: Float
    public var y: Float

    public init(id: Int32, state: Int32, x: Float, y: Float) {
        self.id = id
        self.state = state
        self.x = x
        self.y = y
    }

    /// Make (3) and touching (4). Hover, break, and linger are not a pinch finger.
    public var isDown: Bool { state == 3 || state == 4 }
}

public enum TouchDecoder {
    public static let recordStride = 96
    public static let maxTouches = 16

    public static func decode(_ data: Data, count: Int) -> [RawTouch] {
        let limited = min(max(0, count), maxTouches)
        let available = data.count / recordStride
        let n = min(limited, available)
        guard n > 0 else { return [] }
        var touches: [RawTouch] = []
        touches.reserveCapacity(n)
        data.withUnsafeBytes { raw in
            for index in 0..<n {
                let base = index * recordStride
                let id = raw.loadUnaligned(fromByteOffset: base + 16, as: Int32.self)
                let state = raw.loadUnaligned(fromByteOffset: base + 20, as: Int32.self)
                let x = raw.loadUnaligned(fromByteOffset: base + 32, as: Float.self)
                let y = raw.loadUnaligned(fromByteOffset: base + 36, as: Float.self)
                touches.append(RawTouch(id: id, state: state, x: x, y: y))
            }
        }
        return touches
    }
}

public struct TouchPoint: Equatable, Sendable {
    public var id: Int
    public var x: CGFloat
    public var y: CGFloat

    public init(id: Int, x: CGFloat, y: CGFloat) {
        self.id = id
        self.x = x
        self.y = y
    }
}

public enum GestureEffect: Equatable, Sendable {
    case none
    /// 0 is hidden, 1 is fully open.
    case preview(CGFloat)
    case commitOpen
    case commitClose
    case cancel
}

/// Five-finger pinch opens and five-finger spread closes.
/// The decision window is 80–650 ms from the first stable five-touch frame.
/// Two, three, four, and six touches never commit. A translation with almost
/// no radius change is treated as a swipe and cancelled.
public struct GestureTracker: Sendable {
    private enum Phase: Equatable, Sendable {
        case idle
        case observing
        case locked
        case cooling
    }

    private var phase: Phase = .idle
    private var startTime: TimeInterval = 0
    private var startRadius: CGFloat = 0
    private var startCentroid: CGPoint = .zero
    private var armedOpen = false
    private var didPreview = false
    private var armedIDs: Set<Int> = []

    public init() {}

    public mutating func update(touches: [TouchPoint], time: TimeInterval, isOpen: Bool) -> GestureEffect {
        switch phase {
        case .locked, .cooling:
            if touches.isEmpty {
                phase = .idle
                didPreview = false
            }
            return .none
        case .idle:
            guard touches.count == 5, let radius = Self.radius(of: touches), radius >= 0.05 else {
                return .none
            }
            phase = .observing
            startTime = time
            startRadius = radius
            startCentroid = Self.centroid(of: touches)
            armedOpen = isOpen
            armedIDs = Set(touches.map(\.id))
            didPreview = false
            return .none
        case .observing:
            if touches.count != 5 || Set(touches.map(\.id)) != armedIDs {
                let effect = abandon()
                if touches.isEmpty {
                    phase = .idle
                    didPreview = false
                }
                return effect
            }
            if isOpen != armedOpen {
                return abandon()
            }
            guard let radius = Self.radius(of: touches) else { return abandon() }
            let elapsed = time - startTime
            if elapsed < 0 { return abandon() }
            let centroid = Self.centroid(of: touches)
            let shift = hypot(centroid.x - startCentroid.x, centroid.y - startCentroid.y)
            if shift > 0.12 && radius > startRadius * 0.90 {
                return abandon()
            }
            if elapsed > 0.65 {
                return abandon()
            }
            let visual = progress(radius: radius)
            if thresholdReached(radius: radius), elapsed >= 0.08 {
                phase = .locked
                didPreview = false
                return armedOpen ? .commitClose : .commitOpen
            }
            if visual > 0.08 {
                didPreview = true
                return .preview(min(visual, 0.98))
            }
            return .none
        }
    }

    private mutating func abandon() -> GestureEffect {
        let shouldCancel = didPreview
        didPreview = false
        phase = .cooling
        return shouldCancel ? .cancel : .none
    }

    private func thresholdReached(radius: CGFloat) -> Bool {
        if armedOpen {
            return radius >= startRadius * 1.30
        }
        return radius <= startRadius * 0.70
    }

    private func progress(radius: CGFloat) -> CGFloat {
        let span = startRadius * 0.30
        guard span > 0 else { return armedOpen ? 1 : 0 }
        if armedOpen {
            let amount = (radius - startRadius) / span
            return 1 - min(1, max(0, amount))
        }
        let amount = (startRadius - radius) / span
        return min(1, max(0, amount))
    }

    public static func centroid(of touches: [TouchPoint]) -> CGPoint {
        guard !touches.isEmpty else { return .zero }
        let count = CGFloat(touches.count)
        let x = touches.reduce(CGFloat(0)) { $0 + $1.x } / count
        let y = touches.reduce(CGFloat(0)) { $0 + $1.y } / count
        return CGPoint(x: x, y: y)
    }

    public static func radius(of touches: [TouchPoint]) -> CGFloat? {
        guard touches.count >= 2 else { return nil }
        let center = centroid(of: touches)
        let total = touches.reduce(CGFloat(0)) { partial, touch in
            partial + hypot(touch.x - center.x, touch.y - center.y)
        }
        return total / CGFloat(touches.count)
    }
}
