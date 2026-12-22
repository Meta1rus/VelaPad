import AppKit
import PadCore

extension NSView {
    var motionRate: CAFrameRateRange {
        let rate = Float(max(1, window?.screen?.maximumFramesPerSecond ?? 60))
        return CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
    }
}

enum PageAxis {
    case horizontal, vertical

    func span(_ rect: NSRect) -> CGFloat { self == .vertical ? rect.height : rect.width }
    func point(_ amount: CGFloat) -> NSPoint {
        self == .vertical ? NSPoint(x: 0, y: amount) : NSPoint(x: amount, y: 0)
    }

    func translation(_ amount: CGFloat) -> CATransform3D {
        let p = point(amount)
        return CATransform3DMakeTranslation(p.x, p.y, 0)
    }
}

@MainActor final class PageSlide {
    let axis: PageAxis
    init(axis: PageAxis) { self.axis = axis }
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
    // Keep moving rows out of the search and page controls. Soften their
    // edges only while scrolling vertically so stationary icons stay sharp.
    func fadeScrollingRows(discrete: Bool) {
        guard let layer = viewport.layer else { return }
        let edge = CAGradientLayer()
        edge.frame = layer.bounds
        edge.startPoint = CGPoint(x: 0.5, y: 0)
        edge.endPoint = CGPoint(x: 0.5, y: 1)
        edge.colors = [NSColor.clear.cgColor, NSColor.black.cgColor,
                       NSColor.black.cgColor, NSColor.clear.cgColor]
        let fraction = min(0.13, tileSize.height / max(1, layer.bounds.height) * 0.36)
        edge.locations = [0, NSNumber(value: Double(fraction)), NSNumber(value: 1 - Double(fraction)), 1]
        layer.mask = edge
        if discrete {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak layer, weak edge] in
                if layer?.mask === edge { layer?.mask = nil }
            }
        }
    }

    var pageOffset: CGFloat {
        guard let transform = pageTrack.layer?.sublayerTransform else { return 0 }
        return slide?.axis == .vertical ? transform.m42 : transform.m41
    }

    // AppKit still owns the frames and hit testing of all tiles. Compositing
    // their common parent avoids re-laying out two pages on every scroll event.
    private func movePage(to offset: CGFloat) {
        let transform = (slide?.axis ?? .horizontal).translation(offset)
        guard let layer = pageTrack.layer, !CATransform3DEqualToTransform(layer.sublayerTransform, transform) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = transform
        CATransaction.commit()
    }

    @objc private func renderSwipe(_ link: CADisplayLink) {
        guard let motion = slide, motion.displayLink === link else { link.invalidate(); return }
        guard let offset = motion.nextOffset else { return }
        motion.nextOffset = nil
        movePage(to: offset)
    }

    func followSwipe(delta: CGFloat, time: TimeInterval, axis: PageAxis = .horizontal) {
        guard pageCount > 1, !cells.isEmpty, slide?.landing == nil else { return }
        guard delta != 0 else { slide?.observeInput(on: self); return }
        let motion = slide ?? PageSlide(axis: axis)
        if slide == nil {
            deck.layer?.removeAnimation(forKey: "page")
            deck.layer?.removeAnimation(forKey: "open")
            viewport.layer?.mask = nil
            if axis == .vertical { fadeScrollingRows(discrete: false) }
            slide = motion
        }
        motion.observeInput(on: self)
        let span = motion.axis.span(viewport.bounds)
        motion.gesture.move(delta: delta, time: time, width: span)
        let step = motion.gesture.step
        let target = activePage + step
        let possible = (0..<pageCount).contains(target)
        let changedSide = motion.destination != target
        if changedSide {
            motion.destination = target
            motion.hidePreview()
            // Moving views between parents discards their rendered Retina layers.
            // Give the same deck a second page, clipped by the fixed viewport.
            let offset = motion.axis.point(possible ? CGFloat(step) * span : 0)
            deck.setFrameSize(NSSize(width: viewport.bounds.width + abs(offset.x),
                                     height: viewport.bounds.height + abs(offset.y)))
            deck.setBoundsOrigin(NSPoint(x: min(0, offset.x), y: min(0, offset.y)))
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
        let shift = motion.gesture.offset(width: span, hasNeighbor: possible)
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
        let span = motion.axis.span(viewport.bounds)
        let destination = -CGFloat(page - source) * span
        let complete: () -> Void = { [weak self, weak motion] in
            guard let self, let motion, self.slide === motion else { return }
            self.centerForInput()
        }
        guard window?.isVisible == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let layer = pageTrack.layer, pageOffset != destination else {
            complete()
            return
        }
        let glide = CABasicAnimation(keyPath: "sublayerTransform")
        glide.fromValue = layer.sublayerTransform
        glide.toValue = motion.axis.translation(destination)
        glide.duration = min(0.22, max(0.09, abs(pageOffset - destination) / span * 0.24))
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
        viewport.layer?.mask = nil
        pageTrack.layer?.removeAnimation(forKey: "settle")
        movePage(to: 0)
        deck.setBoundsOrigin(.zero)
        deck.frame = viewport.bounds
    }
}
