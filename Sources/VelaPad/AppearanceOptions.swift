import AppKit
import PadCore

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
    }

    required init?(coder: NSCoder) { fatalError() }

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
