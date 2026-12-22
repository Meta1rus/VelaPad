import Foundation

/// A horizontal stroke owns one page. Its momentum cannot start another stroke.
package struct PageSwipe {
    package private(set) var progress = 0.0
    private var speed = 0.0
    private var last: TimeInterval?
    private var distance = 0.0

    package init() {}

    package mutating func move(delta: Double, time: TimeInterval, width: Double) {
        let span = max(220, min(600, width * 0.55))
        if let last {
            let dt = min(0.1, max(0.006, time - last))
            let instantaneous = delta / dt / span
            speed = speed * 0.48 + instantaneous * 0.52
        }
        last = time
        distance = min(span, max(-span, distance + delta))
        progress = distance / span
    }

    package var step: Int { progress < 0 ? 1 : -1 }

    package func offset(width: Double, hasNeighbor: Bool) -> Double {
        if hasNeighbor { return progress * width }
        return progress * width * 0.13 / (1 + abs(progress) * 2)
    }

    package func destination(from page: Int, pages: Int, time: TimeInterval, cancelled: Bool) -> Int {
        guard !cancelled, let last, (0..<pages).contains(page + step) else { return page }
        let velocity = time - last < 0.11 ? speed : 0
        let flick = abs(distance) >= 24 && abs(velocity) > 0.95 && velocity * progress > 0
        let reversed = velocity * progress < -0.24
        return (abs(progress) >= 0.22 || flick) && !reversed ? page + step : page
    }
}
