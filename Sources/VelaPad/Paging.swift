import AppKit
import PadCore

@MainActor final class PageSlide {
    var gesture = PageSwipe()
    var preview: [TileView] = []
    var destination: Int?
    var landing: Int?
    var idle: Timer?

    // A scroll can lose its final event when focus or the gesture changes.
    // Keep only one inactivity timer for the entire stroke.
    func observeInput(on view: LauncherView) {
        let timeout: TimeInterval = 0.26
        if let idle {
            idle.fireDate = Date(timeIntervalSinceNow: timeout)
            return
        }
        let timer = Timer(timeInterval: timeout, repeats: false) { [weak view, weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let view, view.slide === self else { return }
                // Discard the old velocity. A brief nudge should spring back.
                view.finishSwipe(at: .infinity, cancelled: false)
            }
        }
        idle = timer
        RunLoop.main.add(timer, forMode: .common)
    }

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
        guard pageCount > 1, !cells.isEmpty, slide?.landing == nil else { return }
        guard delta != 0 else { slide?.observeInput(on: self); return }
        let motion = slide ?? PageSlide()
        if slide == nil {
            deck.layer?.removeAnimation(forKey: "page")
            deck.layer?.removeAnimation(forKey: "open")
            slide = motion
        }
        motion.observeInput(on: self)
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
        guard let motion = slide, motion.landing == nil else { return }
        motion.idle?.invalidate()
        motion.idle = nil
        let source = activePage
        let page = motion.gesture.destination(from: source, pages: pageCount, time: time, cancelled: cancelled)
        motion.landing = page
        let width = viewport.bounds.width
        let destination = deck.bounds.minX - CGFloat(page - source) * width
        let complete: () -> Void = { [weak self, weak motion] in
            guard let self, let motion, self.slide === motion else { return }
            self.centerForInput()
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

    // Before hit testing or beginning a new stroke, finish a committed turn.
    // An uncommitted preview must never receive a click or a delete command.
    func centerForInput() {
        guard let motion = slide else { return }
        let page = motion.landing ?? activePage
        resetSlide()
        if page != activePage {
            activePage = page
            selected = searching ? 0 : nil
            rebuild()
            persist()
        }
    }

    func resetSlide() {
        guard let old = slide else { return }
        slide = nil
        old.idle?.invalidate()
        old.hidePreview()
        deck.layer?.removeAnimation(forKey: "position")
        deck.setBoundsOrigin(.zero)
        deck.frame = viewport.bounds
    }
}
