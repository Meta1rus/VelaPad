import AppKit
import PadCore

@MainActor final class PageSlide {
    var gesture = PageSwipe()
    var preview: [TileView] = []
    var destination: Int?
    var settling = false

    func hidePreview() {
        for cell in preview {
            cell.alphaValue = 0
            cell.editing = false
        }
        preview.removeAll(keepingCapacity: true)
    }
}

extension LauncherView {
    func followSwipe(delta: CGFloat, time: TimeInterval) {
        guard pageCount > 1, !cells.isEmpty, slide?.settling != true else { return }
        let motion = slide ?? PageSlide()
        if slide == nil { slide = motion }
        let width = viewport.bounds.width
        motion.gesture.move(delta: delta, time: time, width: width)
        let step = motion.gesture.step
        let target = activePage + step
        let possible = (0..<pageCount).contains(target)
        if motion.destination != target {
            motion.destination = target
            motion.hidePreview()
            // Moving views between parents discards their rendered Retina layers.
            // Give the same deck a second page, clipped by the fixed viewport.
            let offset = possible ? CGFloat(step) * width : 0
            deck.setFrameSize(NSSize(width: width + abs(offset), height: viewport.bounds.height))
            deck.setBoundsOrigin(NSPoint(x: min(0, offset), y: 0))
            if possible {
                // Peek without changing selection, the saved layout or the page indicators.
                let current = activePage
                activePage = target
                let tiles = pageItems()
                activePage = current
                motion.preview = self.tiles(tiles, previewOffset: offset)
            }
        }
        let shift = motion.gesture.offset(width: width, hasNeighbor: possible)
        // Keep the entire tree on pixel boundaries as fingers move. Subpixel
        // origins cause AppKit to rasterize every child again while scrolling.
        let scale = window?.backingScaleFactor ?? 1
        deck.setFrameOrigin(NSPoint(x: deck.bounds.minX + (shift * scale).rounded() / scale, y: 0))
    }

    func finishSwipe(at time: TimeInterval, cancelled: Bool) {
        guard let motion = slide, !motion.settling else { return }
        motion.settling = true
        let source = activePage
        let page = motion.gesture.destination(from: source, pages: pageCount, time: time, cancelled: cancelled)
        let width = viewport.bounds.width
        let destination = deck.bounds.minX - CGFloat(page - source) * width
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
        } completionHandler: { complete() }
        // Interrupted animations need a bounded cleanup path when a Space switches.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { complete() }
    }

    func resetSlide() {
        guard let old = slide else { return }
        slide = nil
        old.hidePreview()
        deck.layer?.removeAnimation(forKey: "position")
        deck.setBoundsOrigin(.zero)
        deck.frame = viewport.bounds
    }
}
