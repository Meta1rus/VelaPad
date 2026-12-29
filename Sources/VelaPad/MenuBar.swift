import AppKit
import PadCore

@MainActor final class MenuBar: NSObject, NSMenuDelegate {
    private(set) var item: NSStatusItem?
    private weak var app: App?
    private var downloads = 0

    func install(for app: App) {
        guard item == nil else { return }
        self.app = app
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        guard let button = item.button else { return }
        button.image = Self.symbol()
        button.imagePosition = .imageLeading
        button.setAccessibilityLabel("VelaPad")
        button.toolTip = tr("VelaPad • Right-click for settings", "VelaPad • Правый щелчок для настроек")
        button.target = self
        button.action = #selector(click(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    func remove() {
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
        app = nil
        downloads = 0
    }

    func updateDownloads(_ count: Int) {
        guard count != downloads else { return }
        downloads = count
        item?.button?.title = count > 0 ? " \(count)" : ""
    }

    @objc private func click(_ sender: NSStatusBarButton) {
        guard let app else { return }
        if let dialog = NSApp.modalWindow {
            NSApp.activate()
            dialog.makeKeyAndOrderFront(nil)
            return
        }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            sender.highlight(true)
            defer { sender.highlight(false) }
            menu().popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
        } else {
            app.toggle()
        }
    }

    func menu() -> NSMenu {
        let menu = NSMenu()
        guard let app else { return menu }
        let title = app.visible ? tr("Hide VelaPad", "Скрыть VelaPad") : tr("Open VelaPad", "Открыть VelaPad")
        menu.addItem(ActionItem(title) { [weak app] in app?.toggle() })
        menu.addItem(ActionItem(tr("Settings…", "Настройки…"), key: ",") { [weak app] in app?.settings() })
        let status = LoginItem.status
        let login = ActionItem(status == .requiresApproval
            ? tr("Allow launch at login…", "Разрешить запуск при входе…")
            : tr("Start at login", "Запускать при входе")) { [weak app] in
            guard let app else { return }
            LoginItem.change(status != .enabled, for: app)
        }
        login.state = status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        let list = NSMenuItem(title: tr("Applications", "Приложения"), action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: list.title)
        submenu.delegate = self
        list.submenu = submenu
        menu.addItem(list)
        app.pad.addLayoutCommands(to: menu)
        menu.addItem(ActionItem(tr("App Store downloads", "Загрузки App Store")) { [weak app] in app?.pad.openStore() })
        menu.addItem(.separator())
        menu.addItem(ActionItem(tr("Quit VelaPad", "Завершить VelaPad"), key: "q") { NSApp.terminate(nil) })
        return menu
    }

    // Keep the main menu cheap to open even with hundreds of applications.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let pad = app?.pad else { return }
        menu.removeAllItems()
        for entry in pad.index {
            guard let app = pad.apps[entry.id] else { continue }
            let item = ActionItem(pad.label(for: app)) { [weak pad] in pad?.activate(Tile(app.id)) }
            let image = pad.cache.image(app).copy() as? NSImage
            image?.size = NSSize(width: 18, height: 18)
            item.image = image
            menu.addItem(item)
        }
        if menu.items.isEmpty {
            menu.addItem(ActionItem(tr("Settings…", "Настройки…")) { [weak self] in self?.app?.settings() })
        }
    }

    // A one-color version of the three tiles and sparkle on VelaPad's icon.
    private static func symbol() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            for (x, y) in [(1, 1), (10, 1), (1, 10)] {
                NSBezierPath(roundedRect: NSRect(x: x, y: y, width: 7, height: 7),
                             xRadius: 2, yRadius: 2).fill()
            }
            let star = NSBezierPath()
            star.move(to: NSPoint(x: 13.5, y: 18))
            for (x, y) in [(18.0, 13.5), (13.5, 9.0), (9.0, 13.5), (13.5, 18.0)] {
                star.curve(to: NSPoint(x: x, y: y), controlPoint1: NSPoint(x: 13.5, y: 13.5),
                           controlPoint2: NSPoint(x: 13.5, y: 13.5))
            }
            star.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "VelaPad"
        return image
    }
}

extension SmokeCheck {
    static func menuWindow(_ app: App) {
        precondition(app.pad.storeURL == nil && NSApp.activationPolicy() == .accessory)
        let event = NSAppleEventDescriptor(eventClass: kCoreEventClass, eventID: kAEOpenApplication,
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        precondition(!LoginItem.background(event: event, arguments: []))
        precondition(LoginItem.background(event: nil, arguments: ["--background"]))
        event.setParam(NSAppleEventDescriptor(enumCode: keyAELaunchedAsLogInItem), forKeyword: keyAEPropData)
        precondition(LoginItem.background(event: event, arguments: []))
        let tray = app.tray
        tray.install(for: app)
        let button = tray.item!.button!
        tray.install(for: app)
        precondition(tray.item?.button === button && button.image?.isTemplate == true)
        app.pad.apply(Catalog.scan())
        tray.updateDownloads(2)
        precondition(button.title == " 2")
        tray.updateDownloads(0)
        let menu = tray.menu()
        precondition((menu.items[2].state == .on) == (LoginItem.status == .enabled))
        print("PASS · manual and login events · menu status matches macOS · \(LoginItem.report())")
        let apps = menu.items.compactMap(\.submenu).first!
        tray.menuNeedsUpdate(apps)
        precondition(apps.numberOfItems == app.pad.index.count && button.title.isEmpty)
        precondition(!app.visible && !app.window.isVisible)
        button.performClick(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            guard app.visible, app.window.isVisible, app.pad.search.currentEditor() != nil,
                  tray.item?.isVisible == true, NSApp.activationPolicy() == .accessory else { exit(1) }
            button.performClick(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                guard !app.visible, !app.window.isVisible, tray.item?.isVisible == true else { exit(1) }
                tray.remove()
                print("PASS · menu bar · background launch · toggle · focus · download count · \(apps.numberOfItems) apps")
                exit(0)
            }
        }
    }
}
