import AppKit
import PadCore

extension LauncherView {
    func addLayoutCommands(to menu: NSMenu) {
        let hidden = layoutState.hiddenIDs
        if !hidden.isEmpty {
            let title = tr("Hidden apps", "Скрытые приложения")
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: title)
            let known = hidden.compactMap { apps[$0] }.sorted { label(for: $0) < label(for: $1) }
            for app in known {
                submenu.addItem(ActionItem(label(for: app)) { [weak self] in
                    self?.setHidden(hidden.subtracting([app.id]))
                })
            }
            if !known.isEmpty { submenu.addItem(.separator()) }
            submenu.addItem(ActionItem(tr("Show all", "Показать все")) { [weak self] in self?.setHidden([]) })
            item.submenu = submenu
            menu.addItem(item)
        }
        menu.addItem(ActionItem(tr("Import Launchpad layout…", "Импортировать раскладку Launchpad…")) {
            [weak self] in self?.importLayout(backup: nil)
        })
        if let storeURL, let url = SavedLayout.latestBackup(for: storeURL) {
            menu.addItem(ActionItem(tr("Restore layout before import…", "Вернуть раскладку до импорта…")) {
                [weak self] in self?.importLayout(backup: url)
            })
        }
    }

    private func importLayout(backup: URL?) {
        guard !inDialog, drag.source == nil else { return }
        guard storeURL != nil, !apps.isEmpty else {
            alert(tr("The layout is not available yet.", "Раскладка пока недоступна."))
            return
        }
        inDialog = true
        defer { inDialog = false }
        NSApp.unhide(nil)
        NSApp.activate()
        do {
            let installed = index.compactMap { apps[$0.id] }
            let dialog = NSAlert()
            let board: Board
            let page: Int
            if let backup {
                let old = try SavedLayout.read(at: backup)
                guard !old.board.tiles.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                var previous = old.board
                Catalog.update(&previous, using: installed)
                board = previous
                page = old.page
                dialog.messageText = tr("Restore the previous layout?", "Вернуть раскладку до импорта?")
                dialog.informativeText = tr("Apps installed since the backup will also be included. Undo with ⌘Z.",
                    "Приложения, установленные после создания копии, тоже останутся на сетке. Отмена через ⌘Z.")
            } else {
                let (grid, merged) = try Catalog.legacyLayout(for: installed)
                var resized = merged
                resized.resize(layoutState.board.grid, currentPage: 0)
                board = resized
                page = 0
                let extra = installed.count - grid.matched
                dialog.messageText = tr("Import Launchpad layout?", "Импортировать раскладку Launchpad?")
                dialog.informativeText = tr("""
                    Matched \(grid.matched) apps in \(grid.folders) folders and on the grid. Skipping \(grid.missing) unavailable apps. Adding \(extra) more apps from this Mac.

                    The old database stays untouched. A backup of your current grid will be saved before import.
                    """, """
                    Найдено приложений — \(grid.matched), папок — \(grid.folders). Пропустим недоступные приложения (\(grid.missing)) и добавим остальные приложения с этого Mac (\(extra)).

                    Исходная база Apple останется без изменений. Перед импортом сохраним копию текущей раскладки.
                    """)
            }
            dialog.addButton(withTitle: tr("Cancel", "Отменить"))
            dialog.addButton(withTitle: backup == nil ? tr("Import", "Импортировать") : tr("Restore", "Восстановить"))
            guard runDialog(dialog) == .alertSecondButtonReturn else { return }
            try replaceGrid(board, page: page, backup: backup == nil)
            window?.makeFirstResponder(search)
        } catch LegacyGrid.Failure.unavailable {
            alert(tr("No readable Launchpad database was found for this account.",
                     "Не удалось найти доступную базу Launchpad для этой учётной записи."))
        } catch LegacyGrid.Failure.activeJournal {
            alert(tr("The Launchpad database has pending writes. Try again later.",
                     "В базе Launchpad есть незавершённые изменения. Повторите попытку позже."))
        } catch LegacyGrid.Failure.noMatches {
            alert(tr("No installed apps matched this grid.", "В этой раскладке нет установленных сейчас приложений."))
        } catch LegacyGrid.Failure.unsupported {
            alert(tr("Unknown Launchpad database format.", "Неизвестный формат базы Launchpad."))
        } catch { alert(error.localizedDescription) }
    }
}
