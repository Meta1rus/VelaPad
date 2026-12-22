import AppKit
import PadCore

@MainActor final class PageSlide {
    var gesture = PageSwipe()
    let neighbor = Plane()
    var destination: Int?
    var settling = false
}

extension LauncherView {
    func followSwipe(delta: CGFloat, time: TimeInterval) {
        guard pageCount > 1, !cells.isEmpty, slide?.settling != true else { return }
        let motion = slide ?? PageSlide()
        if slide == nil {
            slide = motion
            motion.neighbor.wantsLayer = true
            motion.neighbor.frame = viewport.bounds
            viewport.addSubview(motion.neighbor)
        }
        let width = viewport.bounds.width
        motion.gesture.move(delta: delta, time: time, width: width)
        let step = motion.gesture.step
        let target = activePage + step
        let possible = (0..<pageCount).contains(target)
        if motion.destination != target {
            motion.destination = target
            motion.neighbor.subviews = []
            if possible {
                // Peek without changing selection, the saved layout or the page indicators.
                let current = activePage
                activePage = target
                let tiles = pageItems()
                activePage = current
                for (i, tile) in tiles.enumerated() {
                    let cell = TileView(tile: tile, owner: self, frame: frameForSlot(i))
                    cell.editing = editing
                    cell.progress = transfers[tile.id]
                    cell.setAccessibilityElement(false)
                    motion.neighbor.addSubview(cell)
                }
            }
        }
        let shift = motion.gesture.offset(width: width, hasNeighbor: possible)
        deck.setFrameOrigin(NSPoint(x: shift, y: 0))
        motion.neighbor.setFrameOrigin(NSPoint(x: shift + CGFloat(step) * width, y: 0))
    }

    func finishSwipe(at time: TimeInterval, cancelled: Bool) {
        guard let motion = slide, !motion.settling else { return }
        motion.settling = true
        let source = activePage
        let page = motion.gesture.destination(from: source, pages: pageCount, time: time, cancelled: cancelled)
        let width = viewport.bounds.width
        let destination = page == source ? 0 : -CGFloat(motion.gesture.step) * width
        let complete: () -> Void = { [weak self, weak motion] in
            guard let self, let motion, self.slide === motion else { return }
            self.resetSlide()
            if page != source {
                self.activePage = page
                self.selected = self.searching ? 0 : nil
                self.rebuild()
                self.persist()
            }
        }
        guard window?.isVisible == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            complete()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = min(0.24, max(0.1, abs(deck.frame.minX - destination) / width * 0.26))
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            deck.animator().setFrameOrigin(NSPoint(x: destination, y: 0))
            motion.neighbor.animator().setFrameOrigin(
                NSPoint(x: destination + CGFloat(motion.gesture.step) * width, y: 0))
        } completionHandler: { complete() }
        // Interrupted animations need a bounded cleanup path when a Space switches.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { complete() }
    }

    func resetSlide() {
        guard let old = slide else { return }
        slide = nil
        old.neighbor.removeFromSuperview()
        deck.layer?.removeAnimation(forKey: "position")
        deck.setFrameOrigin(.zero)
    }
}
