import AppKit
import PadCore
import UniformTypeIdentifiers

private final class GridPreview: NSView {
    var size = GridSize() { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.quaternaryLabelColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
        let box = bounds.insetBy(dx: 10, dy: 8)
        let dx = box.width / CGFloat(size.columns), dy = box.height / CGFloat(size.rows)
        let side = min(17, min(dx, dy) * 0.65)
        NSColor.controlAccentColor.setFill()
        for i in 0..<size.capacity {
            let x = box.minX + (CGFloat(i % size.columns) + 0.5) * dx
            let y = box.minY + (CGFloat(i / size.columns) + 0.5) * dy
            let rect = NSRect(x: x - side / 2, y: y - side / 2, width: side, height: side)
            NSBezierPath(roundedRect: rect, xRadius: side / 4, yRadius: side / 4).fill()
        }
    }
}

@MainActor final class AppearanceOptions: NSView {
    let columns = NSPopUpButton()
    let rows = NSPopUpButton()
    private let preview = GridPreview()
    private let count = NSTextField(labelWithString: "")
    private let mode = NSPopUpButton()
    private let picture = NSImageView()
    private let blur = NSButton(checkboxWithTitle: tr("Blur picture", "Размыть изображение"), target: nil, action: nil)
    private var chosen: URL?
    private var selection = BackgroundMode.selected
    var grid: GridSize { GridSize(columns: columns.indexOfSelectedItem + 1, rows: rows.indexOfSelectedItem + 1) }

    init(grid: GridSize) {
        super.init(frame: NSRect(x: 0, y: 0, width: 414, height: 404))
        heading(tr("App grid", "Сетка приложений"), at: 372)
        for (control, text, range, value, y) in [
            (columns, tr("Columns", "Столбцы"), GridSize.columnRange, grid.columns, 333),
            (rows, tr("Rows", "Строки"), GridSize.rowRange, grid.rows, 299)
        ] {
            let label = NSTextField(labelWithString: text)
            label.frame = NSRect(x: 12, y: y + 4, width: 91, height: 20)
            control.frame = NSRect(x: 102, y: y, width: 74, height: 27)
            control.addItems(withTitles: range.map(String.init))
            control.selectItem(at: value - 1)
            control.target = self
            control.action = #selector(updateGrid)
            control.setAccessibilityLabel(text)
            addSubview(label)
            addSubview(control)
        }
        let reset = NSButton(title: tr("Reset to 7 × 5", "Вернуть 7 × 5"), target: self, action: #selector(resetGrid))
        reset.frame = NSRect(x: 6, y: 258, width: 166, height: 32)
        addSubview(reset)
        preview.frame = NSRect(x: 194, y: 269, width: 200, height: 105)
        addSubview(preview)
        count.frame = NSRect(x: 8, y: 232, width: 395, height: 21)
        count.textColor = .secondaryLabelColor
        count.font = .systemFont(ofSize: 12)
        addSubview(count)
        updateGrid()
        heading(tr("Background", "Фон"), at: 197)
        mode.frame = NSRect(x: 8, y: 157, width: 213, height: 28)
        mode.addItems(withTitles: [tr("Desktop wallpaper", "Обои рабочего стола"),
                                  tr("VelaPad gradient", "Градиент VelaPad"), tr("Picture", "Своё изображение")])
        mode.setAccessibilityLabel(tr("Background", "Фон"))
        mode.target = self
        mode.action = #selector(selectMode)
        addSubview(mode)
        let choose = NSButton(title: tr("Choose picture…", "Выбрать изображение…"), target: self, action: #selector(choosePicture))
        choose.frame = NSRect(x: 5, y: 118, width: 218, height: 32)
        addSubview(choose)
        picture.frame = NSRect(x: 233, y: 92, width: 162, height: 96)
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.imageFrameStyle = .grayBezel
        addSubview(picture)
        blur.state = BackgroundMode.blurPicture ? .on : .off
        blur.frame = NSRect(x: 10, y: 90, width: 217, height: 22)
        addSubview(blur)
        let hint = NSTextField(wrappingLabelWithString: tr(
            "VelaPad saves its own copy of the picture. The desktop wallpaper stays the same.",
            "VelaPad сохранит копию выбранного изображения. Обои рабочего стола останутся прежними."))
        hint.frame = NSRect(x: 10, y: 9, width: 389, height: 65)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        addSubview(hint)
        if let image = try? BackgroundImage.read(BackgroundImage.location, maxPixels: 340) {
            picture.image = NSImage(cgImage: image, size: .zero)
        } else if selection == .picture { selection = .desktop }
        syncMode()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func syncMode() {
        mode.selectItem(at: BackgroundMode.allCases.firstIndex(of: selection) ?? 0)
        picture.isHidden = selection != .picture
        blur.isEnabled = selection == .picture
    }

    @objc private func selectMode() {
        let value = BackgroundMode.allCases[mode.indexOfSelectedItem]
        if value == .picture && picture.image == nil { choosePicture(); return }
        selection = value
        syncMode()
    }

    @objc private func choosePicture() {
        defer { syncMode() }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.prompt = tr("Choose", "Выбрать")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let image = try? BackgroundImage.read(url, maxPixels: 340) else {
            let alert = NSAlert()
            alert.messageText = tr("Cannot open this picture.", "Не удалось открыть это изображение.")
            alert.runModal()
            return
        }
        chosen = url
        picture.image = NSImage(cgImage: image, size: .zero)
        selection = .picture
    }

    func applyBackground(to pad: LauncherView) {
        let blurred = blur.state == .on
        guard chosen != nil || selection != BackgroundMode.selected || blurred != BackgroundMode.blurPicture else { return }
        pad.shade.configure(selection, picked: chosen, blur: blurred) { [weak pad] error in
            pad?.alert(tr("Could not save the background. ", "Не удалось сохранить фон. ") + error.localizedDescription)
        }
    }

    private func heading(_ text: String, at y: CGFloat) {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.frame = NSRect(x: 12, y: y, width: 330, height: 20)
        addSubview(label)
    }

    @objc func updateGrid() {
        preview.size = grid
        count.stringValue = tr("Up to \(grid.capacity) icons per page. Undo the change with ⌘Z.",
                               "Значков на странице до \(grid.capacity). Изменение можно отменить через ⌘Z.")
    }

    @objc func resetGrid() {
        columns.selectItem(at: Board.columns - 1)
        rows.selectItem(at: Board.rows - 1)
        updateGrid()
    }
}
