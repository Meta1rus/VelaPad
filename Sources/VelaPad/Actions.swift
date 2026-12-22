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
        if !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty {
            alert(tr("Quit \(app.name) before moving it to the Trash.",
                     "Завершите работу «\(app.name)» перед переносом в Корзину."))
            return
        }
        inDialog = true
        defer { inDialog = false }
        let dialog = NSAlert()
        dialog.messageText = tr("Move \(app.name) to the Trash?", "Переместить «\(app.name)» в Корзину?")
        dialog.informativeText = tr("The app will be removed from this Mac.", "Приложение будет удалено с этого Mac.")
            + "\n\n" + app.url.path
        dialog.icon = cache.image(app)
        dialog.addButton(withTitle: tr("Cancel", "Отменить"))
        let confirm = dialog.addButton(withTitle: tr("Move to Trash", "В Корзину"))
        confirm.hasDestructiveAction = true
        guard runDialog(dialog) == .alertSecondButtonReturn, let current = Catalog.read(app.url),
              current.id == id, current.canTrash else { return }
        do {
            try FileManager.default.trashItem(at: current.url, resultingItemURL: nil)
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
            if tile.isFolder {
                menu.addItem(ActionItem(tr("Rename", "Переименовать")) { self.openFolder(tile.id, rename: true) })
                menu.addItem(ActionItem(tr("Ungroup", "Расформировать папку")) {
                    self.change { $0.dissolve(tile.id) }
                    self.rebuild()
                })
            } else {
                menu.addItem(ActionItem(tr("Show in Finder", "Показать в Finder")) { self.reveal(tile.id) })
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
        menu.addItem(ActionItem(tr("Refresh", "Обновить"), key: "r") { self.cache.clear(); self.refresh() })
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
