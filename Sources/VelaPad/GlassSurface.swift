import AppKit
import PadCore

extension GlassTheme {
    private static let key = "glassTheme"
    static var saved: GlassTheme { GlassTheme(UserDefaults.standard.dictionary(forKey: key) ?? [:]) }
    func save() { UserDefaults.standard.set(settings, forKey: Self.key) }

    @MainActor var color: NSColor? {
        switch tint {
        case .neutral: return nil
        case .accent: return .controlAccentColor
        case .blue: return .systemBlue
        case .mint: return .systemMint
        case .violet: return .systemPurple
        case .rose: return .systemPink
        case .amber: return .systemOrange
        }
    }

    @MainActor func fill(opaque: Bool, native: Bool) -> NSColor {
        let weight = CGFloat(depth) / 100
        let shade = NSColor(srgbRed: 0.045, green: 0.052, blue: 0.095, alpha: 1)
        let ink = color?.blended(withFraction: opaque ? 0.72 : 0.50, of: shade) ?? shade
        if opaque { return ink }
        let base: CGFloat = native ? 0 : (style == .clear ? 0.1 : 0.25)
        return ink.withAlphaComponent(base + 0.55 * weight)
    }
}

/// A persistent backdrop, separate from the controls that handle clicks,
/// keyboard focus and dragging. The page track can move without moving glass.
final class GlassSurface: Plane {
    private(set) var effect: NSView?
    private let veil = NSView()
    private(set) var native = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(_ theme: GlassTheme, part: GlassTheme.Part, opaque: Bool) {
        wantsLayer = true
        let enabled = theme.uses(part)
        let radius = theme.radius(for: part)
        native = false
        #if compiler(>=6.2)
        if #available(macOS 26, *), enabled, !opaque {
            let glass = (effect as? NSGlassEffectView) ?? NSGlassEffectView(frame: bounds)
            glass.style = theme.style == .clear ? .clear : .regular
            glass.cornerRadius = radius
            glass.tintColor = theme.color?.withAlphaComponent(theme.style == .clear ? 0.22 : 0.34)
            if glass !== effect {
                glass.autoresizingMask = [.width, .height]
                veil.wantsLayer = true
                veil.frame = bounds
                veil.autoresizingMask = [.width, .height]
                glass.contentView = veil
                addSubview(glass)
                effect = glass
            }
            veil.layer?.backgroundColor = theme.fill(opaque: false, native: true).cgColor
            veil.layer?.cornerRadius = radius
            veil.layer?.cornerCurve = .continuous
            native = true
        }
        #endif
        if native {
            layer?.backgroundColor = nil
            layer?.borderWidth = 0
        } else {
            effect?.removeFromSuperview()
            effect = nil
            if enabled {
                round(radius, fill: theme.fill(opaque: opaque, native: false),
                      border: .white.withAlphaComponent(opaque ? 0.42 : 0.24))
            } else if part == .folders {
                round(34, fill: NSColor(white: 0.08, alpha: opaque ? 1 : 0.49),
                      border: .white.withAlphaComponent(0.21))
            } else {
                layer?.backgroundColor = nil
                layer?.borderWidth = 0
            }
        }
    }
}

extension LauncherView {
    func applyGlass(_ theme: GlassTheme) {
        let opaque = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let refreshFolders = glass != theme || reduceTransparency != opaque
        glass = theme
        reduceTransparency = opaque
        panel.configure(theme, part: .folders, opaque: opaque)
        searchSurface.configure(theme, part: .search, opaque: opaque)
        pageSurface.configure(theme, part: .pages, opaque: opaque)
        search.isBezeled = !theme.uses(.search)
        search.drawsBackground = !theme.uses(.search)
        if refreshFolders { refreshGlassTiles() }
    }

    @objc func systemAppearanceChanged(_ notification: Notification) {
        applyGlass(glass)
        if let screen = window?.screen { shade.update(for: screen) }
        rebuild()
    }
}
