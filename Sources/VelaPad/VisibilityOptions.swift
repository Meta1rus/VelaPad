import AppKit

/// Stage visibility changes locally until the settings dialog is saved.
final class VisibilityOptions: NSView, NSSearchFieldDelegate {
    private let search = NSSearchField()
    private let scroll = NSScrollView()
    private let list = Plane()
    private let summary = NSTextField(labelWithString: "")
    private let empty = NSTextField(labelWithString: tr("No results", "Ничего не найдено"))
    private var entries: [(id: String, button: NSButton)] = []
    private var unavailable: Set<String>
    var hiddenIDs: Set<String> {
        unavailable.union(entries.compactMap { $0.button.state == .on ? $0.id : nil })
    }

    init(pad: LauncherView) {
        let current = pad.layoutState.hiddenIDs
        unavailable = current.subtracting(pad.apps.keys)
        super.init(frame: NSRect(x: 0, y: 0, width: 414, height: 404))
        let help = NSTextField(wrappingLabelWithString: tr(
            "Check apps to hide them from VelaPad and its search. This leaves the apps on your Mac.",
            "Отметьте приложения, которые хотите скрыть из сетки и поиска VelaPad. Они останутся на Mac."))
        help.frame = NSRect(x: 10, y: 353, width: 390, height: 44)
        addSubview(help)
        search.frame = NSRect(x: 10, y: 320, width: 394, height: 26)
        search.placeholderString = tr("Find by either name", "Найти по названию или подписи")
        search.delegate = self
        addSubview(search)
        scroll.frame = NSRect(x: 10, y: 48, width: 394, height: 263)
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = list
        addSubview(scroll)
        let sorted = pad.apps.values.sorted {
            if current.contains($0.id) != current.contains($1.id) { return current.contains($0.id) }
            return pad.label(for: $0).localizedStandardCompare(pad.label(for: $1)) == .orderedAscending
        }
        for app in sorted {
            let label = pad.label(for: app)
            let title = label == app.name ? label : "\(label) (\(app.name))"
            let button = NSButton(checkboxWithTitle: title, target: self, action: #selector(updateCount))
            button.state = current.contains(app.id) ? .on : .off
            button.toolTip = app.url.path
            button.lineBreakMode = .byTruncatingTail
            entries.append((app.id, button))
            list.addSubview(button)
        }
        empty.frame = NSRect(x: 10, y: 8, width: 352, height: 22)
        list.addSubview(empty)
        summary.frame = NSRect(x: 10, y: 13, width: 220, height: 22)
        addSubview(summary)
        let show = NSButton(title: tr("Show all", "Показать все"), target: self, action: #selector(showAll))
        show.frame = NSRect(x: 256, y: 9, width: 154, height: 31)
        addSubview(show)
        filter("")
        updateCount()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func updateCount() {
        summary.stringValue = tr("Hidden apps — ", "Скрыто приложений — ") + String(hiddenIDs.count)
    }

    @objc func showAll() {
        unavailable = []
        for item in entries { item.button.state = .off }
        updateCount()
    }

    func controlTextDidChange(_ notification: Notification) { filter(search.stringValue) }

    func filter(_ text: String) {
        var y: CGFloat = 6
        for entry in entries {
            let button = entry.button
            button.isHidden = !text.isEmpty && !button.title.localizedStandardContains(text)
            if button.isHidden { continue }
            button.frame = NSRect(x: 9, y: y, width: 351, height: 24)
            y += 27
        }
        empty.isHidden = y > 6
        list.frame = NSRect(x: 0, y: 0, width: scroll.contentSize.width,
                            height: max(scroll.contentSize.height, y + 6))
        list.scroll(.zero)
    }
}
