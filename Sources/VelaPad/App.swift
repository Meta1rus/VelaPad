import AppKit
import PadCore

@MainActor final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let dockBadges = DockBadges()
    let installs = InstallMonitor()
    let activation = Activation()
    let pad = LauncherView(frame: .zero)
    let window = PadWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 680),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    var visible = false
    private var presentation = 0
    private var scanning = false
    private var scanAgain = false
    private var lastScan = -Double.infinity
    private var deferredScan: DispatchWorkItem?
    private let scanQueue = DispatchQueue(label: "VelaPad.catalog", qos: .userInitiated)
    private var pendingURLs: [URL] = []
    private var ready = false
    private let benchmarkWindow = CommandLine.arguments.contains("--benchmark-window")
    private let checkRefresh = CommandLine.arguments.contains("--check-refresh")
    private let checkF4 = CommandLine.arguments.contains("--check-f4-window")
    private var checkingWindow: Bool { benchmarkWindow || checkRefresh || checkF4 || CommandLine.arguments.contains("--check-gesture-window") }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.delegate = self
        window.title = "VelaPad"
        window.becomesKeyOnlyIfNeeded = false
        window.hidesOnDeactivate = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.isMovable = false
        window.animationBehavior = .none
        window.contentView = pad
        window.pad = pad
        pad.close = { [weak self] in self?.dismiss() }
        pad.refresh = { [weak self] in self?.rescan() }
        pad.showSettings = { [weak self] in self?.settings() }
        installMenu()
        position()
        pad.layoutSubtreeIfNeeded()
        if checkingWindow {
            pad.storeURL = nil
            ready = true
            activation.owner = self
            DispatchQueue.main.async {
                if self.checkF4 { SmokeCheck.f4Window(self) }
                else if self.checkRefresh { RefreshCheck.start(self) }
                else if self.benchmarkWindow { SmokeCheck.measureDrawing(self) }
                else { SmokeCheck.gestureWindow(self) }
            }
            return
        }
        do { pad.layoutState = try SavedLayout.read() }
        catch {
            // Never replace an unreadable layout with a fresh one.
            pad.storeURL = nil
            pad.alert(tr("Could not read the layout. Changes will stay in memory. ",
                         "Не удалось прочитать раскладку. Изменения останутся в памяти. ") + error.localizedDescription)
        }
        ready = true
        activation.start(self)
        installs.start(self)
        if !pendingURLs.isEmpty { pad.addApps(pendingURLs) }
        let loginLaunch = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if loginLaunch || CommandLine.arguments.contains("--background") { rescan() }
        else { present() }
    }

    func rescan() {
        deferredScan?.cancel()
        if scanning { scanAgain = true; return }
        if pad.drag.source != nil || pad.inDialog || pad.slide != nil {
            let retry = DispatchWorkItem { [weak self] in self?.rescan() }
            deferredScan = retry
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: retry)
            return
        }
        scanning = true
        scanAgain = false
        let extras = pad.layoutState.extras
        let downloads = installs.readableDownloads
        scanQueue.async { [weak self] in
            let scanned = Catalog.scan(extras: extras, downloadFolder: downloads)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scanning = false
                if self.scanAgain || self.pad.drag.source != nil || self.pad.inDialog || self.pad.slide != nil {
                    self.rescan()
                    return
                }
                self.lastScan = ProcessInfo.processInfo.systemUptime
                if self.pad.apps != Dictionary(uniqueKeysWithValues: scanned.map { ($0.id, $0) }) {
                    self.pad.apply(scanned)
                    if self.visible { self.dockBadges.start(on: self.pad) }
                }
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if ready { pad.addApps(urls); present() }
        else { pendingURLs += urls }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        toggle()
        return false
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        if visible { position(); pad.rebuild() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard visible, !pad.inDialog, pad.folderID == nil else { return }
        window.makeKeyAndOrderFront(nil)
        if pad.search.currentEditor() == nil { window.makeFirstResponder(pad.search) }
    }

    func windowDidResignKey(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.visible, !self.window.isKeyWindow, self.pad.drag.source == nil,
                  !self.pad.inDialog, NSApp.modalWindow == nil else { return }
            self.dismiss(deactivate: false)
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        if pad.drag.proxy != nil { pad.finishLocalDrag(nil) }
        if visible && !pad.inDialog && pad.drag.source == nil { dismiss(deactivate: false) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        installs.stop()
        activation.stop()
        if pad.drag.source == nil { pad.persist() }
    }

    func position() {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main else { return }
        pad.shade.update(for: screen)
        let frame = screen.frame, safe = screen.visibleFrame
        pad.safe = NSEdgeInsets(top: max(frame.maxY - safe.maxY, screen.safeAreaInsets.top),
                                left: safe.minX - frame.minX, bottom: max(8, safe.minY - frame.minY),
                                right: frame.maxX - safe.maxX)
        if window.frame != frame { window.setFrame(frame, display: false) }
    }

    func present() {
        guard ready, !pad.inDialog, pad.drag.source == nil else { return }
        presentation &+= 1
        let resume = window.isVisible && !visible
        visible = true
        window.ignoresMouseEvents = false
        position()
        pad.prepare()
        if !checkingWindow {
            dockBadges.start(on: pad)
            if ProcessInfo.processInfo.systemUptime - lastScan > 20 { rescan() }
        }
        if NSApp.isHidden { NSApp.unhide(nil) }
        if !window.isKeyWindow || !window.isVisible { window.makeKeyAndOrderFront(nil) }
        if pad.search.currentEditor() == nil { window.makeFirstResponder(pad.search) }
        // Becoming active is asynchronous when a different app owns the current Space.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.visible, !self.pad.inDialog, self.pad.folderID == nil else { return }
            if !self.window.isKeyWindow { self.window.makeKeyAndOrderFront(nil) }
            if self.pad.search.currentEditor() == nil { self.window.makeFirstResponder(self.pad.search) }
        }
        animateGrid(opening: true, resume: resume)
    }

    private func animateGrid(opening: Bool, resume: Bool) {
        guard let root = pad.layer else { return }
        let start = resume ? root.presentation()?.opacity : nil
        root.removeAnimation(forKey: "fade")
        pad.deck.layer?.removeAnimation(forKey: "open")
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = start ?? (opening ? Float(0) : Float(1))
        fade.toValue = opening ? 1 : 0
        fade.duration = opening ? 0.135 : 0.115
        fade.preferredFrameRateRange = pad.motionRate
        fade.timingFunction = CAMediaTimingFunction(name: opening ? .easeOut : .easeIn)
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = opening
        root.add(fade, forKey: "fade")
        let zoom = CABasicAnimation(keyPath: "transform.scale")
        zoom.fromValue = opening ? 1.055 : 1
        zoom.toValue = opening ? 1 : 1.055
        zoom.duration = opening ? 0.17 : fade.duration
        zoom.preferredFrameRateRange = pad.motionRate
        zoom.timingFunction = fade.timingFunction
        pad.deck.layer?.add(zoom, forKey: "open")
    }

    func dismiss(deactivate: Bool = true, animated: Bool = false) {
        guard visible else { return }
        visible = false
        dockBadges.stop(on: pad)
        pad.resetSlide()
        pad.finishRename()
        if pad.drag.source == nil { pad.persist() }
        let token = presentation
        let finish: () -> Void = { [weak self] in
            guard let self, self.presentation == token, !self.visible, self.window.isVisible else { return }
            self.window.orderOut(nil)
            self.pad.layer?.removeAnimation(forKey: "fade")
            self.window.ignoresMouseEvents = false
            if deactivate && NSApp.isActive { NSApp.hide(nil) }
        }
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            finish()
            return
        }
        // A second pinch can reverse the fade. Its new token makes the old
        // completion harmless. Never keep intercepting clicks while fading.
        window.ignoresMouseEvents = true
        animateGrid(opening: false, resume: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { finish() }
    }

    func toggle() {
        guard !pad.inDialog, pad.drag.source == nil else { return }
        if visible { dismiss(animated: true) } else { present() }
    }

    func installMenu() {
        let main = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(ActionItem(tr("Settings…", "Настройки…"), key: ",") { [weak self] in self?.settings() })
        pad.addLayoutCommands(to: appMenu)
        appMenu.addItem(ActionItem(tr("Close", "Закрыть"), key: "w") { [weak self] in self?.dismiss() })
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: tr("Quit VelaPad", "Завершить VelaPad"),
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        main.addItem(appItem)
        appItem.submenu = appMenu
        let edit = NSMenu(title: tr("Edit", "Правка"))
        let editItem = NSMenuItem()
        main.addItem(editItem)
        editItem.submenu = edit
        for (en, ru, key, action) in [
            ("Cut", "Вырезать", "x", #selector(NSText.cut(_:))),
            ("Copy", "Скопировать", "c", #selector(NSText.copy(_:))),
            ("Paste", "Вставить", "v", #selector(NSText.paste(_:))),
            ("Select All", "Выбрать всё", "a", #selector(NSText.selectAll(_:)))
        ] { edit.addItem(withTitle: tr(en, ru), action: action, keyEquivalent: key) }
        NSApp.mainMenu = main
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(ActionItem(tr("Settings…", "Настройки…")) { [weak self] in self?.settings() })
        pad.addLayoutCommands(to: menu)
        menu.addItem(ActionItem(tr("App Store downloads", "Загрузки App Store")) { [weak self] in
            self?.pad.openStore()
        })
        menu.addItem(.separator())
        for entry in pad.index {
            guard let app = pad.apps[entry.id] else { continue }
            let item = ActionItem(pad.label(for: app)) { [weak self] in self?.pad.activate(Tile(app.id)) }
            let image = pad.cache.image(app).copy() as? NSImage
            image?.size = NSSize(width: 18, height: 18)
            item.image = image
            menu.addItem(item)
        }
        return menu
    }

    func settings() { activation.settings() }
}
