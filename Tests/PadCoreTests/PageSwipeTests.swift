import Testing
@testable import PadCore

@Test func pageSwipeTracksAndSettles() {
    var gesture = PageSwipe()
    gesture.move(delta: -40, time: 0, width: 1000)
    #expect(gesture.offset(width: 1000, hasNeighbor: true) < 0)
    #expect(gesture.destination(from: 0, pages: 2, time: 0.25, cancelled: false) == 0)
    gesture.move(delta: -150, time: 0.3, width: 1000)
    #expect(gesture.destination(from: 0, pages: 2, time: 0.5, cancelled: false) == 1)
    #expect(gesture.destination(from: 0, pages: 2, time: 0.5, cancelled: true) == 0)
    #expect(gesture.destination(from: 1, pages: 2, time: 0.5, cancelled: false) == 1)
    #expect(abs(gesture.offset(width: 1000, hasNeighbor: false)) < 45)
}

@Test func flickAndReleaseInOppositeDirection() {
    var gesture = PageSwipe()
    gesture.move(delta: 12, time: 0, width: 1400)
    gesture.move(delta: 28, time: 0.01, width: 1400)
    #expect(gesture.destination(from: 2, pages: 4, time: 0.02, cancelled: false) == 1)
    gesture.move(delta: -310, time: 0.1, width: 1400)
    gesture.move(delta: 100, time: 0.11, width: 1400)
    #expect(gesture.destination(from: 2, pages: 4, time: 0.12, cancelled: false) == 2)
}
