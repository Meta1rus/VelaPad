import AppKit
import PadCore

/// Real glass on top of a local gradient. A fixed sample avoids opening
/// personal pictures and rebuilding the full launcher for every slider tick.
final class GlassPreview: NSView {
    private let folder = GlassSurface()
    private let search = GlassSurface()
    private let pages = GlassSurface()

    override init(frame: NSRect) {
        super.init(frame: frame)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = 16
        layer?.cornerCurve = .continuous
        folder.frame = NSRect(x: 28, y: 13, width: 84, height: 84)
        search.frame = NSRect(x: 138, y: 55, width: 254, height: 37)
        pages.frame = NSRect(x: 226, y: 13, width: 78, height: 28)
        for surface in [folder, search, pages] { addSubview(surface) }
        let label = NSTextField(labelWithString: tr("Search", "Поиск"))
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.frame = NSRect(x: 173, y: 64, width: 184, height: 20)
        addSubview(label)
        let glass = NSImageView(frame: NSRect(x: 152, y: 65, width: 17, height: 17))
        glass.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        glass.contentTintColor = .white
        addSubview(glass)
        for i in 0..<3 {
            let dot = NSView(frame: NSRect(x: 262 + i * 18 - 18, y: 24, width: 6, height: 6))
            dot.round(3, fill: .white.withAlphaComponent(i == 1 ? 1 : 0.5))
            addSubview(dot)
        }
        let icons: [(String, NSColor)] = [("bolt.fill", .systemOrange), ("cloud.fill", .systemBlue),
                                          ("music.note", .systemPink), ("paperplane.fill", .systemTeal)]
        for (i, icon) in icons.enumerated() {
            let tile = NSView(frame: NSRect(x: 42 + (i % 2) * 31, y: 58 - (i / 2) * 31, width: 25, height: 25))
            tile.round(7, fill: icon.1, border: .white.withAlphaComponent(0.23))
            let symbol = NSImageView(frame: tile.bounds.insetBy(dx: 5, dy: 5))
            symbol.image = NSImage(systemSymbolName: icon.0, accessibilityDescription: nil)
            symbol.contentTintColor = .white
            tile.addSubview(symbol)
            addSubview(tile)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(_ theme: GlassTheme) {
        let opaque = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        folder.configure(theme, part: .folders, opaque: opaque)
        search.configure(theme, part: .search, opaque: opaque)
        pages.configure(theme, part: .pages, opaque: opaque)
        if !theme.uses(.search) {
            search.round(7, fill: .black.withAlphaComponent(0.22), border: .white.withAlphaComponent(0.28))
        }
        pages.isHidden = !theme.uses(.pages)
    }

    override func draw(_ dirtyRect: NSRect) {
        let colors = [NSColor(srgbRed: 0.08, green: 0.22, blue: 0.52, alpha: 1),
                      NSColor(srgbRed: 0.32, green: 0.50, blue: 0.92, alpha: 1),
                      NSColor(srgbRed: 0.58, green: 0.32, blue: 0.79, alpha: 1),
                      NSColor(srgbRed: 0.94, green: 0.49, blue: 0.32, alpha: 1)]
        NSGradient(colors: colors)?.draw(in: bounds, angle: -20)
        let wave = NSBezierPath()
        wave.move(to: NSPoint(x: 0, y: 42))
        wave.curve(to: NSPoint(x: bounds.maxX, y: 86), controlPoint1: NSPoint(x: 118, y: 185),
                   controlPoint2: NSPoint(x: 252, y: -130))
        wave.line(to: NSPoint(x: bounds.maxX, y: 0))
        wave.line(to: .zero)
        wave.close()
        NSGradient(starting: .white.withAlphaComponent(0.23),
                   ending: .systemIndigo.withAlphaComponent(0.45))?.draw(in: wave, angle: -78)
    }
}
