import Foundation
import TrackpadBridge
import PadCore

// The driver can call on any thread. Copy only the four points we need while the
// buffer is valid, then release them as soon as the geometry has been measured.
private let receiveFrame: VPFrameHandler = { generation, device, now, count, xy in
    let points: [CGPoint]
    if count == 4, let xy {
        points = (0..<4).map { CGPoint(x: Double(xy[$0 * 2]), y: Double(xy[$0 * 2 + 1])) }
    } else {
        points = []
    }
    DispatchQueue.main.async {
        Trackpad.shared.consume(generation: generation, device: device, time: now,
                                count: Int(count), points: points)
    }
}

@MainActor final class Trackpad {
    static let shared = Trackpad()
    private init() {}
    private var generation: UInt64 = 0
    private var sensors: [UInt32: Pinch] = [:]
    private var contacts = Set<UInt32>()
    var onFourTouches: (() -> Void)?
    private var onGesture: ((Pinch.Direction) -> Void)?
    private(set) var devices = 0
    private(set) var fourFingerFrames = 0
    var running: Bool { devices > 0 && VPTrackpadsRunning() }

    @discardableResult
    func start(onGesture: @escaping (Pinch.Direction) -> Void) -> Int {
        stop()
        self.onGesture = onGesture
        fourFingerFrames = 0
        devices = Int(VPStartTrackpads(generation, receiveFrame))
        return devices
    }

    func stop() {
        generation &+= 1
        VPStopTrackpads()
        devices = 0
        sensors.removeAll()
        contacts.removeAll()
        onFourTouches = nil
        onGesture = nil
    }

    fileprivate func consume(generation: UInt64, device: UInt32, time: TimeInterval,
                             count: Int, points: [CGPoint]) {
        guard generation == self.generation, devices > 0 else { return }
        recognize(device: device, time: time, count: count, points: points)
    }

    private func recognize(device: UInt32, time: TimeInterval, count: Int, points: [CGPoint]) {
        guard count == 4 else {
            if count < 3 { contacts.remove(device) }
            sensors[device, default: Pinch()].contactCount(count, at: time)
            return
        }
        fourFingerFrames += 1
        if contacts.insert(device).inserted { onFourTouches?() }
        if let motion = sensors[device, default: Pinch()].update(points, at: time) {
            onGesture?(motion)
        }
    }

    // A standalone reader with no driver connection for repeatable AppKit checks.
    static func replay(_ frames: [[CGPoint]], action: @escaping (Pinch.Direction) -> Void) {
        let reader = Trackpad()
        reader.onGesture = action
        for (i, frame) in frames.enumerated() {
            reader.recognize(device: 0, time: Double(i) / 80, count: frame.count, points: frame)
        }
    }

    static func diagnose(seconds: Int) -> Bool {
        let reader = shared
        var inward = 0, outward = 0
        let count = reader.start { direction in
            if direction == .inward { inward += 1 } else { outward += 1 }
        }
        defer { reader.stop() }
        print("Trackpad devices: \(count), running: \(reader.running)")
        fflush(stdout)
        guard reader.running else { return false }
        let deadline = Date().addingTimeInterval(Double(max(0, min(seconds, 120))))
        RunLoop.main.run(until: deadline)
        print("Four-finger frames: \(reader.fourFingerFrames), inward: \(inward), outward: \(outward)")
        return reader.running
    }
}
