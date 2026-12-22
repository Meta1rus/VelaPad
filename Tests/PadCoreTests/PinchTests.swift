import Foundation
import Testing
@testable import PadCore

private func hand(_ scale: Double, dx: Double = 0, dy: Double = 0) -> [CGPoint] {
    [(-0.19, -0.29), (-0.12, 0.15), (0.03, 0.27), (0.18, 0.15)].map {
        CGPoint(x: 0.5 + $0.0 * scale + dx, y: 0.5 + $0.1 * scale + dy)
    }
}

@Test func thumbAndThreeFingers() {
    var pinch = Pinch()
    var hits = [Pinch.Direction]()
    for i in 0...15 {
        let frame = hand(1.0 - Double(i) * 0.035, dx: Double(i) * 0.002)
        if let hit = pinch.update(i.isMultiple(of: 2) ? frame : frame.reversed(), at: Double(i) * 0.01) {
            hits.append(hit)
        }
    }
    pinch.contactCount(3, at: 0.17)
    if let hit = pinch.update(hand(1.45), at: 0.2) { hits.append(hit) }
    pinch.contactCount(0, at: 0.25)
    _ = pinch.update(hand(0.55), at: 0.3)
    if let hit = pinch.update(hand(0.95), at: 0.4) { hits.append(hit) }
    #expect(hits == [.inward, .outward])
}

@Test func swipesTapsAndWrongFingerCounts() {
    for count in 1...5 where count != 4 {
        var pinch = Pinch()
        for i in 0...9 {
            var frame = hand(1 - Double(i) * 0.05)
            frame.append(CGPoint(x: 0.2, y: 0.4))
            let hit = pinch.update(Array(frame.prefix(count)), at: Double(i) * 0.01)
            #expect(hit == nil)
        }
    }
    for (x, y) in [(0.23, 0.0), (0.0, 0.2), (0.07, 0.13), (0.0, 0.0)] {
        var pinch = Pinch()
        for i in 0...20 {
            let t = Double(i) / 20
            let hit = pinch.update(hand(1 - t * 0.08, dx: x * t, dy: y * t), at: t * 0.2)
            #expect(hit == nil)
        }
    }
}

@Test func rejectStaleAndDiscontinuousFrames() {
    var pinch = Pinch()
    _ = pinch.update(hand(1), at: 1)
    let stale = pinch.update(hand(0.5), at: 3)
    let tooFast = pinch.update(hand(1), at: 3.005)
    let replaced = pinch.update(hand(0.9, dx: 0.21), at: 3.05)
    pinch.contactCount(5, at: 3.06)
    let fifth = pinch.update(hand(1), at: 3.11)
    #expect(stale == nil && tooFast == nil && replaced == nil && fifth == nil)
    pinch.contactCount(0, at: 3.15)
    _ = pinch.update(hand(1), at: 3.16)
    let next = pinch.update(hand(0.7), at: 3.28)
    #expect(next == .inward)
}

@Test func asymmetricThumbMotionAndMalformedData() {
    var pinch = Pinch()
    var points = hand(1)
    let broken = pinch.update(Array(repeating: CGPoint(x: Double.nan, y: 0), count: 4), at: 0)
    _ = pinch.update(points, at: 0.1)
    points[0] = CGPoint(x: 0.48, y: 0.54)
    let hit = pinch.update(points, at: 0.23)
    #expect(broken == nil && hit == .inward)
}
