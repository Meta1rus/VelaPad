import AppKit
import PadCore

@MainActor final class IconCache {
    private final class Entry {
        let image: NSImage
        let bitmap: CGImage?
        init(_ image: NSImage, bitmap: CGImage? = nil) {
            self.image = image
            self.bitmap = bitmap
        }
    }

    private let cache = NSCache<NSURL, Entry>()
    private let queue = DispatchQueue(label: "VelaPad.icon-thumbnails", qos: .utility)
    private var generation = 0

    init() {
        cache.countLimit = 200
        cache.totalCostLimit = 56 * 1024 * 1024
    }

    // Decode at most the nearby pages. A serial worker bounds CPU use and owns
    // each bitmap until it delivers an immutable image to the main queue.
    func warm(_ apps: [Application]) {
        let version = generation
        for app in apps where cache.object(forKey: app.url as NSURL) == nil {
            let url = app.url
            queue.async { [weak self] in
                autoreleasepool {
                    let size = 264
                    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                          let context = NSGraphicsContext(bitmapImageRep: rep) else { return }
                    let icon = NSWorkspace.shared.icon(forFile: url.resolvingSymlinksInPath().path)
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = context
                    context.imageInterpolation = .high
                    icon.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
                    NSGraphicsContext.restoreGraphicsState()
                    guard let bitmap = rep.cgImage else { return }
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.generation == version else { return }
                        let thumbnail = NSImage(cgImage: bitmap, size: NSSize(width: 132, height: 132))
                        self.cache.setObject(Entry(thumbnail, bitmap: bitmap), forKey: url as NSURL, cost: size * size * 4)
                    }
                }
            }
        }
    }

    func image(_ app: Application) -> NSImage {
        if let hit = cache.object(forKey: app.url as NSURL) { return hit.image }
        let icon = NSWorkspace.shared.icon(forFile: app.url.resolvingSymlinksInPath().path)
        icon.size = NSSize(width: 128, height: 128)
        cache.setObject(Entry(icon), forKey: app.url as NSURL)
        return icon
    }

    func bitmap(_ app: Application) -> CGImage? { cache.object(forKey: app.url as NSURL)?.bitmap }

    func clear() { generation &+= 1; cache.removeAllObjects() }
}

extension NSView {
    func round(_ radius: CGFloat, fill: NSColor, border: NSColor = .clear) {
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = fill.cgColor
        layer?.borderColor = border.cgColor
        layer?.borderWidth = 1
    }
}

final class TileView: NSView {
    private(set) static var paintCount = 0
    let tile: Tile
    let label: String
    var icons: [NSImage] {
        guard let owner else { return [] }
        return tile.appIDs.prefix(9).compactMap { owner.apps[$0] ?? owner.pending[$0] }.map { owner.cache.image($0) }
    }
    let removable: Bool
    var selected = false { didSet { if selected != oldValue { updateHighlight() } } }
    var dropTarget = false { didSet { if dropTarget != oldValue { updateHighlight() } } }
    var editing = false { didSet { if editing != oldValue { updateAnimation() } } }
    var progress: Progress? {
        didSet {
            if progress !== oldValue {
                invalidateArtwork()
                updateRemoveButton()
            }
        }
    }
    private var removeButton: CAShapeLayer?
    private let artwork = CALayer()
    private var sharedIcon: CALayer?
    private var renderedSize = NSSize.zero
    private var highlight: CALayer?
    private var artworkDirty = true
    weak var owner: LauncherView?
    private var start: NSEvent?
    private var hold: Timer?
    private var consumed = false

    override var isFlipped: Bool { true }
    var iconFrame: NSRect {
        let side = max(24, min(bounds.width * 0.88, bounds.height - 26, 132)).rounded()
        return NSRect(x: ((bounds.width - side) / 2).rounded(), y: 3, width: side, height: side)
    }
    private var closeFrame: NSRect {
        NSRect(x: iconFrame.minX, y: iconFrame.minY, width: 21, height: 21)
    }

    init(tile: Tile, owner: LauncherView, frame: NSRect) {
        self.tile = tile
        self.owner = owner
        self.label = tile.title ?? owner.apps[tile.id].map { owner.label(for: $0) }
            ?? owner.pending[tile.id]?.name ?? ""
        self.removable = !tile.isFolder && owner.apps[tile.id]?.canTrash == true
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.addSublayer(artwork)
        toolTip = label
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(tile.isFolder ? tr("Folder ", "Папка ") + label : label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        alphaValue == 0 ? nil : super.hitTest(point)
    }

    override func accessibilityPerformPress() -> Bool {
        owner?.activate(tile)
        return true
    }

    override func layout() {
        super.layout()
        if removeButton?.isHidden == false { updateRemoveButton() }
        if selected || dropTarget { updateHighlight() }
    }

    override var wantsUpdateLayer: Bool { true }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if window?.backingScaleFactor != artwork.contentsScale { invalidateArtwork() }
    }

    func invalidateArtwork() {
        artworkDirty = true
        needsDisplay = true
    }

    override func updateLayer() { prepareArtwork() }

    // Reuse the thumbnail pixels directly for ordinary apps. Only the small
    // text strip needs its own backing store. Dynamic tiles keep a full canvas.
    private var thumbnail: CGImage? {
        guard progress == nil, !tile.isFolder, tile.id != "com.apple.iCal",
              let owner, owner.badges[tile.id] == nil, let app = owner.apps[tile.id] else { return nil }
        return owner.cache.bitmap(app)
    }

    func prepareArtwork() {
        let scale = window?.backingScaleFactor ?? 1
        guard artworkDirty || renderedSize != bounds.size ||
              artwork.contentsScale != scale || artwork.contents == nil else { return }
        let icon = thumbnail
        let top = icon == nil ? 0 : max(0, iconFrame.maxY - 3)
        let canvas = NSRect(x: 0, y: top, width: bounds.width, height: bounds.height - top)
        let width = Int(ceil(bounds.width * scale))
        let height = Int(ceil(canvas.height * scale))
        guard width > 0, height > 0, let bitmap = CGContext(data: nil, width: width,
            height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        bitmap.translateBy(x: 0, y: CGFloat(height))
        bitmap.scaleBy(x: scale, y: -scale)
        bitmap.translateBy(x: 0, y: -top)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
        paint(includeIcon: icon == nil)
        NSGraphicsContext.restoreGraphicsState()
        guard let image = bitmap.makeImage() else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let icon {
            let picture = sharedIcon ?? CALayer()
            if sharedIcon == nil {
                picture.name = "thumbnail"
                layer?.insertSublayer(picture, above: artwork)
                sharedIcon = picture
            }
            picture.frame = iconFrame
            picture.contentsScale = scale
            picture.contents = icon
        } else {
            sharedIcon?.removeFromSuperlayer()
            sharedIcon = nil
        }
        artwork.frame = canvas
        artwork.contentsScale = scale
        artwork.contents = image
        CATransaction.commit()
        renderedSize = bounds.size
        artworkDirty = false
    }

    func updateGlass() {
        if tile.isFolder { invalidateArtwork() }
        if selected || dropTarget { updateHighlight() }
    }

    private func updateHighlight() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard selected || dropTarget, let layer else { highlight?.isHidden = true; return }
        let shape = highlight ?? CALayer()
        if highlight == nil {
            shape.borderWidth = 1
            layer.insertSublayer(shape, below: artwork)
            highlight = shape
        }
        shape.frame = iconFrame.insetBy(dx: -2, dy: -2)
        let theme = owner?.glass ?? GlassTheme()
        let tinted = theme.uses(.folders)
        shape.cornerRadius = tinted ? min(shape.bounds.width / 2, theme.radius(for: .folders) * 0.65) : 19
        let color = tinted ? theme.color ?? .white : NSColor.white
        shape.backgroundColor = color.withAlphaComponent(dropTarget ? 0.38 : 0.19).cgColor
        shape.borderColor = NSColor.white.withAlphaComponent(dropTarget ? 0.95 : 0.38).cgColor
        shape.isHidden = false
    }

    // The edit affordance is tiny compared with the Retina icon and label.
    // Toggle its layer without invalidating the bitmap of every tile.
    private func updateRemoveButton() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard editing, removable, progress == nil, let layer else {
            removeButton?.isHidden = true
            return
        }
        let button = removeButton ?? CAShapeLayer()
        if removeButton == nil {
            button.name = "remove"
            button.cornerRadius = closeFrame.height * 0.5
            button.backgroundColor = NSColor(white: 0.95, alpha: 0.98).cgColor
            button.strokeColor = NSColor.darkGray.cgColor
            button.fillColor = nil
            button.lineWidth = 1.7
            button.lineCap = .round
            let mark = CGMutablePath()
            mark.move(to: CGPoint(x: 7, y: 7))
            mark.addLine(to: CGPoint(x: 14, y: 14))
            mark.move(to: CGPoint(x: 7, y: 14))
            mark.addLine(to: CGPoint(x: 14, y: 7))
            button.path = mark
            layer.addSublayer(button)
            removeButton = button
        }
        button.contentsScale = window?.backingScaleFactor ?? 1
        button.frame = closeFrame
        button.isHidden = false
    }

    private func updateAnimation() {
        updateRemoveButton()
        layer?.removeAnimation(forKey: "jiggle")
        guard editing, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let jiggle = CABasicAnimation(keyPath: "transform.rotation.z")
        jiggle.fromValue = -0.024
        jiggle.toValue = 0.024
        jiggle.autoreverses = true
        jiggle.repeatCount = .infinity
        jiggle.duration = Double.random(in: 0.095...0.135)
        jiggle.preferredFrameRateRange = motionRate
        jiggle.timeOffset = Double.random(in: 0...0.18)
        layer?.add(jiggle, forKey: "jiggle")
    }

    private func drawFolder(_ rect: NSRect) {
        let body = rect.insetBy(dx: rect.width * 0.087, dy: rect.height * 0.087)
        let theme = owner?.glass ?? GlassTheme()
        let enabled = theme.uses(.folders)
        let radius = body.width * (enabled ? 0.10 + 0.002 * CGFloat(theme.roundness) : 0.23)
        let path = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 4
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.shadowColor = .black.withAlphaComponent(0.24)
        shadow.set()
        let opaque = owner?.reduceTransparency == true
        let fill = enabled ? theme.fill(opaque: opaque, native: false) : NSColor(white: 0.9, alpha: 0.25)
        fill.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        // Keep small folder previews in the cached icon bitmap. Only the
        // opened folder needs a live glass layer during page transitions.
        if enabled && !opaque {
            let shine: CGFloat = theme.style == .regular ? 0.28 : 0.16
            NSGradient(starting: .white.withAlphaComponent(shine),
                       ending: .white.withAlphaComponent(0.035))?.draw(in: path, angle: 62)
        }
        NSColor.white.withAlphaComponent(enabled ? 0.46 : 0.32).setStroke()
        path.lineWidth = 0.8
        path.stroke()
        let cell = body.width * 0.27
        for (i, image) in icons.enumerated() {
            let item = NSRect(x: body.midX + CGFloat(i % 3 - 1) * cell - cell / 2,
                              y: body.midY + CGFloat(i / 3 - 1) * cell - cell / 2,
                              width: cell, height: cell)
            image.draw(in: item, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    private func paintDate(in rect: NSRect) {
        // The system icon can contain a miniature month grid or no date at all.
        // Draw an opaque page behind the current date on either variant.
        let page = NSRect(x: rect.minX + rect.width * 0.16, y: rect.minY + rect.height * 0.296,
                          width: rect.width * 0.68, height: rect.height * 0.59)
        NSColor(white: 0.992, alpha: 1).setFill()
        NSBezierPath(roundedRect: page, xRadius: 9, yRadius: 9).fill()
        let now = Date()
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let formatter = DateFormatter()
        formatter.locale = Locale.autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate("EEE")
        let day = String(Calendar.autoupdatingCurrent.component(.day, from: now))
        let top = formatter.string(from: now).uppercased()
        for (text, position, size, weight, tint) in [
            (top, 0.091, 0.147, NSFont.Weight.semibold, NSColor.white),
            (day, 0.259, 0.506, NSFont.Weight.light, NSColor.black)
        ] {
            let frame = NSRect(x: rect.minX, y: rect.minY + rect.height * position,
                               width: rect.width, height: rect.height * size * 1.28)
            (text as NSString).draw(in: frame, withAttributes: [.paragraphStyle: paragraph,
                .foregroundColor: tint, .font: NSFont.systemFont(ofSize: rect.height * size, weight: weight)])
        }
    }

    override func draw(_ dirtyRect: NSRect) { paint() }

    private func paint(includeIcon: Bool = true) {
        Self.paintCount &+= 1
        let rect = iconFrame
        NSGraphicsContext.current?.imageInterpolation = .high
        if tile.isFolder { drawFolder(rect) }
        else if includeIcon {
            icons.first?.draw(in: rect, from: .zero, operation: .sourceOver,
                              fraction: progress == nil ? 1 : 0.54, respectFlipped: true, hints: nil)
        }
        if tile.id == "com.apple.iCal" && progress == nil { paintDate(in: rect) }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.75)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        var text = NSRect(x: 1, y: rect.maxY + 1, width: bounds.width - 2, height: 21)
        let size = max(11, min(14, rect.width * 0.145))
        let font = NSFont.systemFont(ofSize: size, weight: .medium)
        if let fresh = owner?.layoutState.newInstalls, progress == nil,
           tile.appIDs.contains(where: fresh.contains) {
            text = text.insetBy(dx: 10, dy: 0)
            let width = min(text.width, (label as NSString).size(withAttributes: [.font: font]).width)
            let dot = NSRect(x: text.midX - width / 2 - 10, y: text.minY + size * 0.37, width: 6, height: 6)
            NSColor.systemCyan.setFill()
            NSBezierPath(ovalIn: dot).fill()
        }
        (label as NSString).draw(in: text, withAttributes: [.foregroundColor: NSColor.white,
            .font: font, .paragraphStyle: style, .shadow: shadow])
        if let badge = Badge.display(tile.appIDs.compactMap({ owner?.badges[$0] })) {
            let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            let width = max(22, (badge as NSString).size(withAttributes: [.font: font]).width + 12)
            let bubble = NSRect(x: rect.maxX - width, y: rect.minY, width: width, height: 22)
            NSColor.systemRed.setFill()
            NSBezierPath(roundedRect: bubble, xRadius: 11, yRadius: 11).fill()
            (badge as NSString).draw(in: bubble.offsetBy(dx: 0, dy: 3),
                withAttributes: [.font: font, .foregroundColor: NSColor.white, .paragraphStyle: style])
        }
        if let progress {
            let center = NSPoint(x: rect.midX, y: rect.midY)
            NSColor.black.withAlphaComponent(0.68).setFill()
            NSBezierPath(ovalIn: NSRect(x: center.x - 19, y: center.y - 19, width: 38, height: 38)).fill()
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: 16, startAngle: -90,
                          endAngle: CGFloat(progress.fractionCompleted) * 360 - 90)
            arc.lineWidth = 2
            NSColor.white.setStroke()
            arc.stroke()
            let glyph = progress.isPaused ? "▶" : progress.isPausable ? "Ⅱ" : "↓"
            (glyph as NSString).draw(in: NSRect(x: center.x - 14, y: center.y - 9, width: 28, height: 22),
                withAttributes: [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 14),
                                 .paragraphStyle: style])
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
        let point = convert(event.locationInWindow, from: nil)
        consumed = false
        if editing && removable && progress == nil && closeFrame.contains(point) {
            consumed = true
            owner?.confirmTrash(tile.id)
            return
        }
        start = event
        alphaValue = 0.72
        hold = Timer.scheduledTimer(withTimeInterval: 0.65, repeats: false) { [weak self] _ in
            guard let self, self.start != nil else { return }
            self.consumed = true
            self.alphaValue = 1
            self.owner?.pinnedEdit = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        hold?.invalidate()
        alphaValue = 1
        defer { start = nil }
        guard !consumed, start != nil, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        if event.modifierFlags.contains(.command) && !tile.isFolder { owner?.reveal(tile.id) }
        else if owner?.pinnedEdit == true && !tile.isFolder { owner?.pinnedEdit = false }
        else { owner?.activate(tile) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start, let owner else { return }
        let a = start.locationInWindow, b = event.locationInWindow
        guard hypot(a.x-b.x, a.y-b.y) >= 5 else { return }
        hold?.invalidate()
        consumed = true
        self.start = nil
        alphaValue = 1
        owner.beginDrag(self, event: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        owner?.menu(for: tile, event: event)
    }
}
