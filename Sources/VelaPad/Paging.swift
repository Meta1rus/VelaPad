import AppKit
import PadCore

extension NSView {
    var motionRate: CAFrameRateRange {
        let rate = Float(max(1, window?.screen?.maximumFramesPerSecond ?? 60))
        return CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
    }
}

@MainActor final class PageSlide {
    var gesture = PageSwipe()
    var preview: [TileView] = []
    var destination: Int?
    var landing: Int?
    var idle: Timer?
    var displayLink: CADisplayLink?
    var nextOffset: CGFloat?

    func stopFrames() {
        displayLink?.invalidate()
        displayLink = nil
        idle?.invalidate()
        idle = nil
    }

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
    var pageOffset: CGFloat { viewport.layer?.sublayerTransform.m41 ?? 0 }

    // AppKit still owns the frames and hit testing of all tiles. Compositing
    // their common parent avoids re-laying out two pages on every scroll event.
    private func movePage(to x: CGFloat) {
        guard pageOffset != x else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        viewport.layer?.sublayerTransform = CATransform3DMakeTranslation(x, 0, 0)
        CATransaction.commit()
    }

    @objc private func renderSwipe(_ link: CADisplayLink) {
        guard let motion = slide, motion.displayLink === link else { link.invalidate(); return }
        guard let offset = motion.nextOffset else { return }
        motion.nextOffset = nil
        movePage(to: offset)
    }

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
        let changedSide = motion.destination != target
        if changedSide {
            motion.destination = target
            motion.hidePreview()
            // Moving views between parents discards their rendered Retina layers.
            // Give the same deck a second page, clipped by the fixed viewport.
            let offset = possible ? CGFloat(step) * width : 0
            deck.setFrameSize(NSSize(width: width + abs(offset), height: viewport.bounds.height))
            deck.setBoundsOrigin(NSPoint(x: min(0, offset), y: 0))
            deck.setFrameOrigin(deck.bounds.origin)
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
        let scale = window?.backingScaleFactor ?? 1
        let offset = (shift * scale).rounded() / scale
        // Show the first movement immediately. Subsequent touch events share
        // one update per display refresh, even during event tracking.
        if motion.displayLink == nil, window?.isVisible == true {
            let link = displayLink(target: self, selector: #selector(renderSwipe(_:)))
            link.preferredFrameRateRange = motionRate
            motion.displayLink = link
            link.add(to: .main, forMode: .common)
        }
        if changedSide || motion.displayLink == nil {
            motion.nextOffset = nil
            movePage(to: offset)
        } else {
            motion.nextOffset = offset
        }
    }

    func finishSwipe(at time: TimeInterval, cancelled: Bool) {
        guard let motion = slide, motion.landing == nil else { return }
        motion.stopFrames()
        if let offset = motion.nextOffset { movePage(to: offset) }
        let source = activePage
        let page = motion.gesture.destination(from: source, pages: pageCount, time: time, cancelled: cancelled)
        motion.landing = page
        let width = viewport.bounds.width
        let destination = -CGFloat(page - source) * width
        let complete: () -> Void = { [weak self, weak motion] in
            guard let self, let motion, self.slide === motion else { return }
            self.centerForInput()
        }
        guard window?.isVisible == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let layer = viewport.layer, pageOffset != destination else {
            complete()
            return
        }
        let glide = CABasicAnimation(keyPath: "sublayerTransform")
        glide.fromValue = layer.sublayerTransform
        glide.toValue = CATransform3DMakeTranslation(destination, 0, 0)
        glide.duration = min(0.22, max(0.09, abs(pageOffset - destination) / width * 0.24))
        glide.timingFunction = CAMediaTimingFunction(name: .easeOut)
        glide.preferredFrameRateRange = motionRate
        CATransaction.begin()
        CATransaction.setCompletionBlock(complete)
        movePage(to: destination)
        layer.add(glide, forKey: "settle")
        CATransaction.commit()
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
        old.stopFrames()
        old.hidePreview()
        viewport.layer?.removeAnimation(forKey: "settle")
        movePage(to: 0)
        deck.setBoundsOrigin(.zero)
        deck.frame = viewport.bounds
    }
}
