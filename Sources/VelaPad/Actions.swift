import AppKit
import PadCore

final class ActionItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: key)
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func invoke() { handler() }
}

extension LauncherView {
    // A nonactivating panel can remain above a regular alert, particularly when
    // a Dock or menu command is invoked while another app owns keyboard focus.
    @discardableResult
    func runDialog(_ alert: NSAlert) -> NSApplication.ModalResponse {
        let panel = window
        let level = panel?.level
        let previous = inDialog
        inDialog = true
        defer {
            inDialog = previous
            if let level { panel?.level = level }
            if panel?.isVisible == true, NSApp.isActive { panel?.makeKey() }
        }
        NSApp.unhide(nil)
        NSApp.activate()
        panel?.level = .normal
        alert.window.level = .modalPanel
        alert.window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        alert.window.center()
        alert.window.makeKeyAndOrderFront(nil)
        return alert.runModal()
    }

    func activate(_ item: Tile) {
        if item.isFolder { openFolder(item.id); return }
        if let progress = transfers[item.id], !progress.isFinished {
            if progress.isPaused { progress.resume() }
            else if progress.isPausable { progress.pause() }
            else { openStore() }
            return
        }
        guard let app = apps[item.id] else { return }
        close()
        NSWorkspace.shared.openApplication(at: app.url, configuration: .init()) { [weak self] _, error in
            if let error {
                DispatchQueue.main.async {
                    NSApp.activate()
                    self?.alert(error.localizedDescription)
                    self?.refresh()
                }
            } else {
                DispatchQueue.main.async { self?.markOpened(item.id) }
            }
        }
    }

    func reveal(_ id: String) {
        guard let app = apps[id] else { return }
        close()
        NSWorkspace.shared.activateFileViewerSelecting([app.url])
    }

    func rename(_ item: Tile) {
        guard !inDialog, drag.source == nil else { return }
        if item.isFolder { openFolder(item.id, rename: true); return }
        guard let app = apps[item.id] else { return }
        let dialog = NSAlert()
        dialog.messageText = tr("Rename in VelaPad", "Переименовать в VelaPad")
        dialog.informativeText = tr("The Finder name will stay “\(app.name)”. You can search by either name.",
            "В Finder сохранится название «\(app.name)». В поиске VelaPad будут работать оба названия.")
        dialog.icon = cache.image(app)
        let field = NSTextField(string: label(for: app))
        field.frame = NSRect(x: 0, y: 0, width: 320, height: 26)
        field.placeholderString = app.name
        field.setAccessibilityLabel(tr("App name", "Название приложения"))
        dialog.accessoryView = field
        dialog.addButton(withTitle: tr("Save", "Сохранить"))
        dialog.addButton(withTitle: tr("Cancel", "Отменить")).keyEquivalent = "\u{1B}"
        dialog.window.initialFirstResponder = field
        if runDialog(dialog) == .alertFirstButtonReturn { setLabel(item.id, to: field.stringValue) }
        window?.makeFirstResponder(folderID == nil ? search : self)
    }

    func openStore() {
        close()
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/App Store.app"))
    }

    func alert(_ reason: String) {
        inDialog = true
        defer { inDialog = false }
        let dialog = NSAlert()
        dialog.messageText = "VelaPad"
        dialog.informativeText = reason
        runDialog(dialog)
    }

    func confirmTrash(_ id: String) {
        guard let app = apps[id], app.canTrash, transfers[id] == nil else { return }
        guard let request = TrashRequest(app) else {
            alert(TrashRequest.Failure.changed.localizedDescription)
            refresh()
            return
        }
        if request.running {
            alert(tr("Quit \(app.name) before moving it to the Trash.",
                     "Завершите работу «\(app.name)» перед переносом в Корзину."))
            return
        }
        inDialog = true
        defer { inDialog = false }
        let dialog = NSAlert()
        dialog.messageText = tr("Move \(app.name) to the Trash?", "Переместить «\(app.name)» в Корзину?")
        dialog.informativeText = tr("Only this app bundle will move to the Trash. You can put it back in Finder.",
                                    "В Корзину переместится только этот пакет приложения. Его можно вернуть через Finder.")
            + "\n\n" + app.url.path
        dialog.icon = cache.image(app)
        dialog.addButton(withTitle: tr("Cancel", "Отменить")).keyEquivalent = "\r"
        let confirm = dialog.addButton(withTitle: tr("Move to Trash", "В Корзину"))
        confirm.hasDestructiveAction = true
        guard runDialog(dialog) == .alertSecondButtonReturn, transfers[id] == nil else { return }
        do {
            try request.recycle()
            refresh()
        } catch { alert(error.localizedDescription) }
    }

    func menu(for tile: Tile?, event: NSEvent) {
        let menu = NSMenu()
        if let tile, let transfer = transfers[tile.id] {
            if transfer.isPausable || transfer.isPaused {
                let title = transfer.isPaused ? tr("Resume", "Продолжить") : tr("Pause", "Приостановить")
                menu.addItem(ActionItem(title) { self.activate(tile) })
            }
            if transfer.isCancellable {
                menu.addItem(ActionItem(tr("Cancel transfer…", "Отменить загрузку…")) { self.cancelInstall(transfer) })
            }
            menu.addItem(ActionItem(tr("App Store", "App Store")) { self.openStore() })
            menu.addItem(.separator())
        } else if let tile {
            menu.addItem(ActionItem(tr("Open", "Открыть")) { self.activate(tile) })
            menu.addItem(ActionItem(tr("Rename…", "Переименовать…")) { self.rename(tile) })
            if tile.isFolder {
                menu.addItem(ActionItem(tr("Ungroup", "Расформировать папку")) {
                    self.change { $0.dissolve(tile.id) }
                    self.rebuild()
                })
            } else {
                if layoutState.labels?[tile.id] != nil {
                    menu.addItem(ActionItem(tr("Restore original name", "Вернуть исходное название")) {
                        self.setLabel(tile.id, to: "")
                    })
                }
                menu.addItem(ActionItem(tr("Show in Finder", "Показать в Finder")) { self.reveal(tile.id) })
                menu.addItem(ActionItem(tr("Hide from VelaPad", "Скрыть из VelaPad")) {
                    self.setHidden(self.layoutState.hiddenIDs.union([tile.id]))
                })
                if let folderID, let pos = layoutState.board.position(folderID) {
                    menu.addItem(ActionItem(tr("Move out of folder", "Вынести из папки")) {
                        self.closeFolder()
                        self.change { $0.move(tile.id, page: pos.page, slot: pos.index + 1) }
                        self.rebuild()
                    })
                }
                if apps[tile.id]?.canTrash == true {
                    menu.addItem(ActionItem(tr("Move to Trash…", "Переместить в Корзину…")) {
                        self.confirmTrash(tile.id)
                    })
                }
            }
            menu.addItem(.separator())
        }
        menu.addItem(ActionItem(pinnedEdit ? tr("Done", "Готово") : tr("Edit apps", "Изменить расположение")) {
            self.pinnedEdit.toggle()
        })
        menu.addItem(ActionItem(tr("Refresh", "Обновить"), key: "r") { self.refreshIcons() })
        if tile == nil { addLayoutCommands(to: menu) }
        menu.addItem(ActionItem(tr("Settings…", "Настройки…"), key: ",") { self.showSettings() })
        menu.addItem(ActionItem(tr("Close", "Закрыть")) { self.close() })
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    func addApps(_ urls: [URL]) {
        let valid = urls.filter { Catalog.read($0) != nil }
        guard !valid.isEmpty else { return }
        for url in valid where !layoutState.extras.contains(url) { layoutState.extras.append(url) }
        persist()
        refresh()
    }
}
