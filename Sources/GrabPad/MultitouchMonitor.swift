import Darwin
import Foundation
import GrabPadCore

/// Reads the private MultitouchSupport framework. The binary lives in the dyld
/// shared cache on current macOS, so it is loaded with dlopen rather than a link.
/// Failure disables the monitor and leaves the hotkey path working.
final class MultitouchMonitor: @unchecked Sendable {
    var onTouches: (@MainActor ([TouchPoint], TimeInterval) -> Void)?
    var onFailure: (@MainActor (String) -> Void)?

    private let lock = NSLock()
    private var handle: UnsafeMutableRawPointer?
    private var devices: [OpaquePointer] = []
    private var running = false
    private var badFrames = 0
    private var lastHop = 0.0
    private var lastCount = -1

    private typealias CreateList = @convention(c) () -> Unmanaged<CFMutableArray>?
    private typealias RegisterCallback = @convention(c) (
        OpaquePointer,
        @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Void
    ) -> Void
    private typealias DeviceStart = @convention(c) (OpaquePointer, Int32) -> Void
    private typealias DeviceStop = @convention(c) (OpaquePointer) -> Void

    private var createList: CreateList?
    private var register: RegisterCallback?
    private var startDevice: DeviceStart?
    private var stopDevice: DeviceStop?

    func start() {
        lock.lock()
        let already = running
        lock.unlock()
        if already { return }
        guard load() else {
            DispatchQueue.main.async { [weak self] in
                self?.onFailure?("dlopen")
            }
            return
        }
        guard let createList else { return }
        guard let listRef = createList() else {
            DispatchQueue.main.async { [weak self] in
                self?.onFailure?("no-device")
            }
            return
        }
        let list = listRef.takeRetainedValue()
        let count = CFArrayGetCount(list)
        guard count > 0, let register, let startDevice else {
            DispatchQueue.main.async { [weak self] in
                self?.onFailure?("no-device")
            }
            return
        }
        liveMonitor = self
        var started: [OpaquePointer] = []
        for index in 0..<count {
            guard let pointer = CFArrayGetValueAtIndex(list, index) else { continue }
            let device = OpaquePointer(pointer)
            register(device, grabpadTouchCallback)
            startDevice(device, 0)
            started.append(device)
        }
        lock.lock()
        devices = started
        running = !started.isEmpty
        lock.unlock()
        if started.isEmpty {
            DispatchQueue.main.async { [weak self] in
                self?.onFailure?("no-device")
            }
        }
    }

    func stop() {
        lock.lock()
        let current = devices
        devices = []
        running = false
        lock.unlock()
        if let stopDevice {
            for device in current {
                stopDevice(device)
            }
        }
        if liveMonitor === self {
            liveMonitor = nil
        }
    }

    fileprivate func ingest(_ data: UnsafeMutableRawPointer?, count: Int, time: TimeInterval) {
        let now = CFAbsoluteTimeGetCurrent()
        let byteCount = count * TouchDecoder.recordStride
        var touches: [RawTouch] = []
        if let data, count > 0, byteCount > 0, byteCount <= TouchDecoder.recordStride * TouchDecoder.maxTouches {
            let buffer = Data(bytes: data, count: byteCount)
            touches = TouchDecoder.decode(buffer, count: count)
        }
        let plausible = touches.contains { $0.x.isFinite && $0.y.isFinite && $0.x > -0.5 && $0.x < 1.5 }
        if count > 0 && !plausible {
            badFrames += 1
            if badFrames == 30 {
                DispatchQueue.main.async { [weak self] in
                    self?.stop()
                    self?.onFailure?("struct")
                }
            }
            return
        }
        if plausible { badFrames = 0 }
        let down = touches.filter(\.isDown).map {
            TouchPoint(id: Int($0.id), x: CGFloat($0.x), y: CGFloat($0.y))
        }
        let changed = down.count != lastCount
        if !changed && now - lastHop < 0.016 { return }
        lastHop = now
        lastCount = down.count
        let stamp = time
        DispatchQueue.main.async { [weak self] in
            self?.onTouches?(down, stamp)
        }
    }

    private func load() -> Bool {
        if createList != nil { return true }
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_NOW) else { return false }
        self.handle = handle
        guard let list = dlsym(handle, "MTDeviceCreateList"),
              let callback = dlsym(handle, "MTRegisterContactFrameCallback"),
              let start = dlsym(handle, "MTDeviceStart"),
              let stop = dlsym(handle, "MTDeviceStop")
        else { return false }
        createList = unsafeBitCast(list, to: CreateList.self)
        register = unsafeBitCast(callback, to: RegisterCallback.self)
        startDevice = unsafeBitCast(start, to: DeviceStart.self)
        stopDevice = unsafeBitCast(stop, to: DeviceStop.self)
        return true
    }
}

nonisolated(unsafe) private weak var liveMonitor: MultitouchMonitor?

private func grabpadTouchCallback(
    _ device: OpaquePointer?,
    _ data: UnsafeMutableRawPointer?,
    _ count: Int32,
    _ timestamp: Double,
    _ frame: Int32
) {
    liveMonitor?.ingest(data, count: Int(count), time: timestamp)
}
