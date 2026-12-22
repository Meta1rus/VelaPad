import Foundation

/// A direction, not a toggle. A late spreading event must never reopen a closed pad.
package struct Pinch {
    package enum Direction { case inward, outward }
    private var reference: Shape?
    private var began = 0.0
    private var previous: Double?
    private var consumed = false

    package init() {}

    // Geometry is independent of the order in which the driver reports contacts.
    // Approximate the physical aspect ratio of a Mac trackpad before measuring distances.
    private struct Shape {
        let center: CGPoint
        let distances: [Double]
        let scale: Double

        init?(_ points: [CGPoint]) {
            guard points.count == 4, points.allSatisfy({
                (-0.05...1.05).contains($0.x) && (-0.05...1.05).contains($0.y)
            }) else { return nil }
            let p = points.map { CGPoint(x: $0.x, y: $0.y * 0.65) }
            center = CGPoint(x: p.map(\.x).reduce(0, +) / 4, y: p.map(\.y).reduce(0, +) / 4)
            var gaps = [Double]()
            for i in 0..<3 {
                for j in (i + 1)..<4 {
                    gaps.append(hypot(p[i].x - p[j].x, p[i].y - p[j].y))
                }
            }
            guard gaps.min()! > 0.008 else { return nil }
            distances = gaps.sorted()
            scale = gaps.reduce(0, +) / 6
        }
    }

    /// One stroke can only fire once. Keep the latch across brief three-finger gaps.
    package mutating func update(_ points: [CGPoint], at now: TimeInterval) -> Direction? {
        guard now.isFinite else { return nil }
        if let previous, now < previous || now - previous > 0.28 { self = Pinch() }
        previous = now
        if points.count < 3 { self = Pinch(); return nil }
        if points.count > 4 { consumed = true }
        guard !consumed, let shape = Shape(points) else { return nil }
        guard let start = reference, now - began < 1.1 else {
            reference = shape
            began = now
            return nil
        }

        let delta = shape.scale - start.scale
        let threshold = max(0.047, start.scale * (delta < 0 ? 0.23 : 0.29))
        guard now - began >= 0.022, abs(delta) >= threshold else { return nil }
        let drift = hypot(shape.center.x - start.center.x, shape.center.y - start.center.y)
        guard drift <= max(0.058, abs(delta) * 1.1) else { return nil }

        // A thumb can approach three nearly stationary fingertips. At least three of the
        // six sorted distances must move in concert, even for this asymmetric pinch.
        let matching = zip(shape.distances, start.distances).filter { current, old in
            (current - old) * (delta < 0 ? -1 : 1) > max(0.009, old * 0.09)
        }.count
        guard matching >= 3 else { return nil }
        consumed = true
        return delta < 0 ? .inward : .outward
    }

    /// A frame with no positions is sufficient for a lift, a partial lift or a fifth finger.
    package mutating func contactCount(_ count: Int, at now: TimeInterval) {
        if count <= 2 { self = Pinch() }
        if count > 4 { consumed = true }
        previous = now
    }
}
