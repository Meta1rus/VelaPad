import AppKit
import PadCore

private final class Swatch: NSButton {
    var color: NSColor?
    override func draw(_ dirtyRect: NSRect) {
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 5, dy: 5))
        (color ?? .lightGray).withAlphaComponent(isEnabled ? 1 : 0.3).setFill()
        circle.fill()
        if color == nil {
            NSColor.secondaryLabelColor.setStroke()
            let slash = NSBezierPath()
            slash.move(to: NSPoint(x: 9, y: 9))
            slash.line(to: NSPoint(x: 23, y: 23))
            slash.lineWidth = 2
            slash.stroke()
        }
        if state == .on {
            NSColor.labelColor.withAlphaComponent(isEnabled ? 0.85 : 0.25).setStroke()
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 2, dy: 2))
            ring.lineWidth = 1.8
            ring.stroke()
        }
    }
}

@MainActor final class GlassOptions: NSView {
    private let preview = GlassPreview(frame: NSRect(x: 6, y: 287, width: 424, height: 110))
    private let styles = NSSegmentedControl(labels: [tr("Regular", "Обычное"),
        tr("Clear", "Прозрачное"), tr("Classic", "Классика")], trackingMode: .selectOne, target: nil, action: nil)
    private let depth = NSSlider()
    private let radius = NSSlider()
    private let depthText = NSTextField(labelWithString: "")
    private let radiusText = NSTextField(labelWithString: "")
    private var swatches: [Swatch] = []
    private var toggles: [NSButton] = []
    private let note = NSTextField(wrappingLabelWithString: "")
    private(set) var theme: GlassTheme

    init(theme: GlassTheme) {
        self.theme = theme
        super.init(frame: NSRect(x: 0, y: 0, width: 436, height: 404))
        addSubview(preview)
        styles.frame = NSRect(x: 3, y: 245, width: 430, height: 32)
        styles.segmentDistribution = .fillEqually
        styles.target = self
        styles.action = #selector(edit)
        styles.setAccessibilityLabel(tr("Material", "Материал"))
        addSubview(styles)
        func label(_ title: String, y: CGFloat) {
            let text = NSTextField(labelWithString: title)
            text.frame = NSRect(x: 8, y: y, width: 117, height: 20)
            text.font = .systemFont(ofSize: 13, weight: .medium)
            addSubview(text)
        }
        label(tr("Tint", "Оттенок"), y: 209)
        let colors = [tr("Neutral", "Без оттенка"), tr("System accent", "Акцент macOS"),
                      tr("Blue", "Синий"), tr("Mint", "Мятный"), tr("Violet", "Фиолетовый"),
                      tr("Rose", "Розовый"), tr("Amber", "Янтарный")]
        for (i, tint) in GlassTheme.Tint.allCases.enumerated() {
            var sample = GlassTheme()
            sample.tint = tint
            let button = Swatch(frame: NSRect(x: 119 + i * 45, y: 204, width: 32, height: 32))
            button.tag = i
            button.title = ""
            button.isBordered = false
            button.color = sample.color
            button.toolTip = colors[i]
            button.setAccessibilityLabel(colors[i])
            button.target = self
            button.action = #selector(edit)
            swatches.append(button)
            addSubview(button)
        }
        for (slider, text, title, y) in [(depth, depthText, tr("Darkening", "Затемнение"), 169.0),
                                          (radius, radiusText, tr("Roundness", "Скругление"), 131.0)] {
            label(title, y: y + 1)
            slider.frame = NSRect(x: 121, y: y, width: 248, height: 24)
            slider.minValue = 0
            slider.maxValue = 100
            slider.isContinuous = true
            slider.setAccessibilityLabel(title)
            slider.target = self
            slider.action = #selector(edit)
            addSubview(slider)
            text.alignment = .right
            text.frame = NSRect(x: 371, y: y + 1, width: 55, height: 20)
            text.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            text.textColor = .secondaryLabelColor
            addSubview(text)
        }
        let parts = [tr("Search", "Поиск"), tr("Folders", "Папки"), tr("Page dots", "Индикатор страниц")]
        for (i, name) in parts.enumerated() {
            let button = NSButton(checkboxWithTitle: name, target: self, action: #selector(edit))
            button.frame = NSRect(x: 9 + i * 125, y: 89, width: i == 2 ? 172 : 119, height: 24)
            toggles.append(button)
            addSubview(button)
        }
        note.frame = NSRect(x: 9, y: 3, width: 248, height: 65)
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: 12)
        addSubview(note)
        let reset = NSButton(title: tr("Reset glass", "Сбросить стекло"), target: self, action: #selector(resetGlass))
        reset.frame = NSRect(x: 261, y: 24, width: 174, height: 32)
        addSubview(reset)
        loadControls()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc func resetGlass() {
        theme = GlassTheme()
        loadControls()
    }

    private func loadControls() {
        styles.selectedSegment = GlassTheme.Style.allCases.firstIndex(of: theme.style) ?? 0
        depth.integerValue = theme.depth
        radius.integerValue = theme.roundness
        for (button, part) in zip(toggles, GlassTheme.Part.allCases) {
            button.state = theme.parts.contains(part) ? .on : .off
        }
        updatePreview()
    }

    @objc private func edit(_ sender: NSControl) {
        if let swatch = sender as? Swatch { theme.tint = GlassTheme.Tint.allCases[swatch.tag] }
        if styles.selectedSegment >= 0 { theme.style = GlassTheme.Style.allCases[styles.selectedSegment] }
        theme.depth = depth.integerValue
        theme.roundness = radius.integerValue
        theme.parts = Set(zip(toggles, GlassTheme.Part.allCases).compactMap { $0.state == .on ? $1 : nil })
        updatePreview()
    }

    private func updatePreview() {
        let on = theme.style != .classic
        for (button, tint) in zip(swatches, GlassTheme.Tint.allCases) {
            button.isEnabled = on
            button.state = theme.tint == tint ? .on : .off
            button.setAccessibilityValue(button.state == .on ? 1 : 0)
            button.needsDisplay = true
        }
        for toggle in toggles { toggle.isEnabled = on }
        depth.isEnabled = on
        radius.isEnabled = on
        depthText.stringValue = "\(theme.depth) %"
        radiusText.stringValue = "\(theme.roundness) %"
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            note.stringValue = tr("Reduce Transparency is on in macOS.", "В macOS включено уменьшение прозрачности.")
            depth.isEnabled = false
        } else if !on {
            note.stringValue = tr("Classic appearance without glass.", "Прежнее оформление без стекла.")
        } else if #available(macOS 26, *) {
            note.stringValue = tr("The preview updates as you adjust Liquid Glass.",
                                  "Изменения Liquid Glass сразу видны в примере выше.")
        } else {
            note.stringValue = tr("A tinted background replaces Liquid Glass on this Mac.",
                                  "На этом Mac доступен полупрозрачный фон с оттенком.")
        }
        preview.update(theme)
    }
}
