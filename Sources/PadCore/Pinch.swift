import Foundation

// Track the spread around the centroid, so a four-finger swipe alone cannot toggle the pad.
package struct Pinch {
    private var origin: Double?
    private var fired = false

    package init() {}

    package mutating func update(_ points: [CGPoint], opening: Bool) -> Bool {
        guard points.count == 4 else {
            if points.count < 3 { origin = nil; fired = false }
            return false
        }
        let midX = points.map(\.x).reduce(0, +) / 4
        let midY = points.map(\.y).reduce(0, +) / 4
        let radius = points.map { hypot($0.x - midX, $0.y - midY) }.reduce(0, +) / 4
        guard let origin else { self.origin = radius; return false }
        guard !fired, origin > 0.02 else { return false }
        if opening ? radius < origin * 0.68 : radius > origin * 1.42 {
            fired = true
            return true
        }
        return false
    }
}
