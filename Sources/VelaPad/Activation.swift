import AppKit
import Carbon.HIToolbox
import PadCore

@MainActor final class Activation: NSObject {
    static let shortcuts: [(name: String, key: Int, modifiers: Int)] = [
        ("⌃⌥Space", kVK_Space, controlKey | optionKey),
        ("F4", kVK_F4, 0),
        ("⌥Space", kVK_Space, optionKey),
        ("⌃⌥L", kVK_ANSI_L, controlKey | optionKey),
        (tr("Off", "Выкл."), -1, 0)
    ]
    static let corners = [tr("Off", "Выкл."), tr("Top left", "Слева вверху"),
                          tr("Top right", "Справа вверху"), tr("Bottom left", "Слева внизу"),
                          tr("Bottom right", "Справа внизу")]
    weak var owner: App?
    private var hotKey: EventHotKeyRef?
    private var f4Key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var cornerTimer: Timer?
    private var cornerSince: TimeInterval?
    private var cornerTriggered = false
    private var globalGesture: Any?
    private var localGesture: Any?
    private var pinch = Pinch()
    private var health: Timer?
    private var workspaceTokens: [NSObjectProtocol] = []
    private var sleeping = false
    private var inactiveSession = false
    private var screensAsleep = false
    private weak var gestureFeedback: NSTextField?
    private var fallbackContact = false
    private var suspended: Bool { sleeping || inactiveSession || screensAsleep }

    // Keep the stored popup indices stable for installations that used F4 as their only shortcut.
    static var primaryIndices: [Int] { shortcuts.indices.filter { shortcuts[$0].key != kVK_F4 } }
    static func primaryIndex(_ saved: Int) -> Int {
        guard shortcuts.indices.contains(saved) else { return 0 }
        return shortcuts[saved].key == kVK_F4 ? shortcuts.count - 1 : saved
    }
    private var shortcutIndex: Int { Self.primaryIndex(UserDefaults.standard.integer(forKey: "shortcut")) }
    private var useF4: Bool { UserDefaults.standard.object(forKey: "openWithF4") as? Bool ?? true }
    private var cornerIndex: Int { UserDefaults.standard.integer(forKey: "corner") }
    private var gestures: Bool { UserDefaults.standard.bool(forKey: "pinch") }

    func start(_ app: App) {
        owner = app
        UserDefaults.standard.register(defaults: ["pinch": true])
        watchWorkspace()
        installKeyHandler()
        configure()
    }

    func installKeyHandler() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context -> OSStatus in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr, key.signature == 0x56454C41, key.id == 1 || key.id == 2 else {
                return OSStatus(eventNotHandledErr)
            }
            let controller = Unmanaged<Activation>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { controller.owner?.toggle() }
            return noErr
        }, 1, &type, context, &handler)
    }

    @discardableResult func registerF4() -> Bool {
        guard handler != nil else { return false }
        return RegisterEventHotKey(UInt32(kVK_F4), 0, EventHotKeyID(signature: 0x56454C41, id: 2),
                                   GetApplicationEventTarget(), 0, &f4Key) == noErr
    }

    private func releaseShortcuts() {
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
        if let f4Key { UnregisterEventHotKey(f4Key); self.f4Key = nil }
    }

    func stop() {
        releaseShortcuts()
        if let handler { RemoveEventHandler(handler); self.handler = nil }
        cornerTimer?.invalidate()
        let center = NSWorkspace.shared.notificationCenter
        for token in workspaceTokens { center.removeObserver(token) }
        workspaceTokens.removeAll()
        clearMonitors()
    }

    private func watchWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspaceTokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    switch name {
                    case NSWorkspace.willSleepNotification: self.sleeping = true
                    case NSWorkspace.didWakeNotification: self.sleeping = false
                    case NSWorkspace.screensDidSleepNotification: self.screensAsleep = true
                    case NSWorkspace.screensDidWakeNotification: self.screensAsleep = false
                    case NSWorkspace.sessionDidResignActiveNotification: self.inactiveSession = true
                    default: self.inactiveSession = false
                    }
                    self.configureGestures()
                }
            })
        }
    }

    private func clearMonitors() {
        Trackpad.shared.stop()
        health?.invalidate()
        health = nil
        if let globalGesture { NSEvent.removeMonitor(globalGesture); self.globalGesture = nil }
        if let localGesture { NSEvent.removeMonitor(localGesture); self.localGesture = nil }
    }

    private func configure() {
        releaseShortcuts()
        let shortcut = Self.shortcuts[shortcutIndex]
        if shortcut.key >= 0 {
            let code = RegisterEventHotKey(UInt32(shortcut.key), UInt32(shortcut.modifiers),
                                           EventHotKeyID(signature: 0x56454C41, id: 1),
                                           GetApplicationEventTarget(), 0, &hotKey)
            if code != noErr || handler == nil {
                owner?.pad.alert(tr("Shortcut unavailable. Choose another in VelaPad settings.",
                                    "Сочетание занято или недоступно. Выберите другое в настройках VelaPad."))
            }
        }
        if useF4 { registerF4() }
        cornerTimer?.invalidate()
        if (1...4).contains(cornerIndex) {
            cornerTimer = Timer.scheduledTimer(withTimeInterval: 0.10, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkCorner() }
            }
        }
        configureGestures()
    }

    private func configureGestures() {
        clearMonitors()
        pinch = Pinch()
        fallbackContact = false
        guard gestures && !suspended else { return }
        let count = Trackpad.shared.start { [weak self] direction in self?.perform(direction) }
        Trackpad.shared.onFourTouches = { [weak self] in self?.showContacts() }
        if count >= 0 {
            let check = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    if !Trackpad.shared.running { self?.configureGestures() }
                }
            }
            check.tolerance = 1.5
            health = check
        }
        if count <= 0 {
            // Fallback when no direct device is available. Never listen to both sources at once.
            globalGesture = NSEvent.addGlobalMonitorForEvents(matching: .gesture) { [weak self] event in
                self?.track(event)
            }
            localGesture = NSEvent.addLocalMonitorForEvents(matching: .gesture) { [weak self] event in
                self?.track(event)
                return event
            }
        }
    }

    private func track(_ event: NSEvent) {
        guard event.type == .gesture else { return }
        let points = event.allTouches().filter {
            $0.type == .indirect && $0.phase.isSubset(of: .touching)
        }.map(\.normalizedPosition)
        if points.count < 3 { fallbackContact = false }
        if points.count == 4 && !fallbackContact {
            fallbackContact = true
            showContacts()
        }
        guard let direction = pinch.update(points, at: event.timestamp) else { return }
        perform(direction)
    }

    private func showContacts() {
        guard let gestureFeedback else { return }
        gestureFeedback.stringValue = tr("Four touches detected", "Обнаружено четыре касания")
        gestureFeedback.textColor = .labelColor
    }

    func perform(_ direction: Pinch.Direction) {
        if let gestureFeedback {
            let text = direction == .inward
                ? tr("Pinch detected", "Сведение распознано")
                : tr("Spread detected", "Разведение распознано")
            gestureFeedback.stringValue = text
            gestureFeedback.textColor = .systemGreen
            return
        }
        guard let owner, !suspended, !owner.pad.inDialog, owner.pad.drag.source == nil,
              NSEvent.pressedMouseButtons == 0 else { return }
        switch direction {
        case .inward where !owner.visible:
            owner.present()
        case .outward where owner.visible:
            owner.dismiss(animated: true)
        default: break
        }
    }

    private func checkCorner() {
        let p = NSEvent.mouseLocation
        let index = cornerIndex
        let inside = NSScreen.screens.contains { screen in
            let f = screen.frame
            let x = index == 1 || index == 3 ? f.minX : f.maxX
            let y = index <= 2 ? f.maxY : f.minY
            return abs(p.x - x) <= 3 && abs(p.y - y) <= 3
        }
        guard inside, NSEvent.pressedMouseButtons == 0 else {
            cornerSince = nil
            cornerTriggered = false
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard let cornerSince else { self.cornerSince = now; return }
        if !cornerTriggered && now - cornerSince > 0.18 {
            cornerTriggered = true
            owner?.toggle()
        }
    }

    // macOS may assign the very same pinch to the Apps browser. Only read this
    // preference. Changes always go through the user's own System Settings.
    static var appleAppGesture: Bool? {
        let value = CFPreferencesCopyAppValue("trackpadAppBrowseEnabled" as CFString,
                                              "com.apple.Spotlight" as CFString)
        return (value as? NSNumber)?.boolValue
    }

    @objc private func trackpadSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension?MoreGestures")
            else { return }
        if NSApp.modalWindow != nil { NSApp.abortModal() }
        owner?.dismiss(deactivate: false)
        NSWorkspace.shared.open(url)
    }

    func settings() {
        guard let owner, !owner.pad.inDialog, owner.pad.drag.source == nil else { return }
        owner.pad.inDialog = true
        // The nonactivating grid can steal focus back when an AppKit popup
        // or the picture picker closes. Keep just the settings window on screen.
        let resumeGrid = owner.visible && owner.window.isVisible
        if resumeGrid { owner.window.orderOut(nil) }
        defer {
            gestureFeedback = nil
            owner.pad.inDialog = false
            if resumeGrid && owner.visible {
                owner.window.makeKeyAndOrderFront(nil)
                if owner.pad.folderID == nil { owner.window.makeFirstResponder(owner.pad.search) }
            }
        }
        NSApp.unhide(nil)
        NSApp.activate()
        let dialog = NSAlert()
        dialog.messageText = tr("VelaPad Settings", "Настройки VelaPad")
        let appearance = AppearanceOptions(grid: owner.pad.layoutState.board.grid)
        let glass = GlassOptions(theme: owner.pad.glass)
        let visibility = VisibilityOptions(pad: owner.pad)
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 364, height: 320))
        let downloads = NSButton(checkboxWithTitle: tr("Add apps from Downloads automatically",
            "Добавлять .app из «Загрузок» автоматически"), target: nil, action: nil)
        downloads.frame = NSRect(x: 0, y: 291, width: 364, height: 24)
        let wasWatching = Catalog.downloads != nil
        downloads.state = wasWatching ? .on : .off
        box.addSubview(downloads)
        let access: String
        if !wasWatching {
            access = tr("Downloads monitoring is off", "Проверка загрузок выключена")
        } else if owner.installs.accessPending {
            access = tr("Waiting for macOS permission", "Ожидается разрешение macOS")
        } else if owner.installs.readableDownloads == nil {
            access = tr("No access. Check Privacy → Files & Folders.", "Нет доступа. Проверьте раздел «Файлы и папки».")
        } else {
            access = tr("Watching Downloads", "Папка «Загрузки» подключена")
        }
        let status = NSTextField(labelWithString: access)
        status.frame = NSRect(x: 18, y: 270, width: 346, height: 20)
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 12)
        box.addSubview(status)
        func popup(_ text: String, _ items: [String], _ index: Int, y: CGFloat) -> NSPopUpButton {
            let label = NSTextField(labelWithString: text)
            label.frame = NSRect(x: 0, y: y + 4, width: 175, height: 20)
            box.addSubview(label)
            let button = NSPopUpButton(frame: NSRect(x: 174, y: y, width: 190, height: 28))
            button.addItems(withTitles: items)
            button.selectItem(at: items.indices.contains(index) ? index : 0)
            button.setAccessibilityLabel(text)
            box.addSubview(button)
            return button
        }
        let badges = NSButton(checkboxWithTitle: tr("Dock badges (requires Accessibility)",
            "Счётчики Dock (нужен Универсальный доступ)"), target: nil, action: nil)
        badges.frame = NSRect(x: 0, y: 242, width: 364, height: 24)
        badges.state = UserDefaults.standard.bool(forKey: "dockBadges") ? .on : .off
        box.addSubview(badges)
        let indices = Self.primaryIndices
        let key = popup(tr("Shortcut", "Клавиши"), indices.map { Self.shortcuts[$0].name },
                        indices.firstIndex(of: shortcutIndex) ?? 0, y: 208)
        let corner = popup(tr("Hot corner", "Активный угол"), Self.corners, cornerIndex, y: 173)
        let login = NSButton(checkboxWithTitle: tr("Start in the menu bar at login",
            "Запускать в строке меню при входе"), target: nil, action: nil)
        login.frame = NSRect(x: 0, y: 139, width: 364, height: 24)
        let registered = LoginItem.status
        login.state = registered == .enabled ? .on : .off
        if registered == .requiresApproval {
            login.title = tr("Allow launch at login in macOS…", "Разрешить запуск при входе в macOS…")
        }
        box.addSubview(login)
        let f4 = NSButton(checkboxWithTitle: tr("Open and close VelaPad with F4",
                                                 "Открывать и закрывать VelaPad по F4"), target: nil, action: nil)
        f4.frame = NSRect(x: 0, y: 103, width: 364, height: 24)
        f4.state = useF4 ? .on : .off
        box.addSubview(f4)
        let unavailable = useF4 && f4Key == nil
        let f4Note = NSTextField(wrappingLabelWithString: unavailable
            ? tr("F4 is unavailable. Free the key and click Save to retry.",
                 "F4 занята или недоступна. Освободите клавишу и нажмите «Сохранить» для повторной попытки.")
            : tr("If the key opens Spotlight, press Fn + F4.",
                 "Если открывается Spotlight, нажмите Fn + F4."))
        f4Note.textColor = unavailable ? .systemOrange : .secondaryLabelColor
        f4Note.font = .systemFont(ofSize: 12)
        f4Note.frame = NSRect(x: 18, y: 43, width: 346, height: 56)
        box.addSubview(f4Note)
        let tips = NSTextField(wrappingLabelWithString: tr(
            "Scroll the wheel to turn pages. Drag an app to the Dock and release it between two icons to keep it there.",
            "Колесо мыши листает страницы. Чтобы закрепить приложение в Dock, перетащите его между значками программ."))
        tips.font = .systemFont(ofSize: 12)
        tips.textColor = .secondaryLabelColor
        tips.frame = NSRect(x: 18, y: 0, width: 346, height: 49)
        box.addSubview(tips)
        let trackpad = NSView(frame: NSRect(x: 0, y: 0, width: 364, height: 320))
        let gesture = NSButton(checkboxWithTitle: tr("Four-finger pinch and spread",
                                                "Сведение и разведение четырёх пальцев"), target: nil, action: nil)
        gesture.frame = NSRect(x: 0, y: 291, width: 364, height: 24)
        gesture.state = gestures ? .on : .off
        trackpad.addSubview(gesture)
        let mode = !gestures ? tr("Gesture off", "Жест выключен") : Trackpad.shared.running
            ? tr("Trackpad connected", "Трекпад подключён") : tr("AppKit fallback", "Резервный режим AppKit")
        let feedback = NSTextField(labelWithString: mode)
        feedback.font = .systemFont(ofSize: 13, weight: .semibold)
        feedback.frame = NSRect(x: 18, y: 256, width: 346, height: 22)
        trackpad.addSubview(feedback)
        gestureFeedback = feedback
        let hint = NSTextField(wrappingLabelWithString: tr(
            "Test here with your thumb and three fingers. The status above will change without closing this window. Outside settings, pinch opens the grid and spreading closes it.",
            "Для проверки сведите большой и три других пальца, затем разведите их. Строка выше покажет распознанный жест. Вне настроек сведение открывает сетку, а разведение закрывает её."))
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 12)
        hint.frame = NSRect(x: 18, y: 161, width: 346, height: 88)
        trackpad.addSubview(hint)
        let note = NSTextField(wrappingLabelWithString: "")
        note.font = .systemFont(ofSize: 12)
        note.frame = NSRect(x: 18, y: 80, width: 346, height: 72)
        switch Self.appleAppGesture {
        case true:
            note.textColor = .systemOrange
            note.stringValue = tr("Spotlight also uses this pinch. Turn off the Apps gesture in Trackpad → More Gestures.",
                                  "Этот жест также вызывает Spotlight. Отключите сведение пальцев в разделе «Трекпад» → «Другие жесты».")
        case false:
            note.stringValue = tr("The macOS pinch to show apps is off. Spotlight is still available from the keyboard.",
                                  "Системный жест показа приложений выключен. Spotlight по-прежнему доступен с клавиатуры.")
        case nil:
            note.stringValue = tr("If two launchers appear, turn off the macOS pinch in Trackpad → More Gestures.",
                                  "Если открываются два меню, отключите сведение пальцев в разделе «Трекпад» → «Другие жесты».")
        }
        trackpad.addSubview(note)
        let system = NSButton(title: tr("Trackpad Settings…", "Настройки трекпада…"),
                              target: self, action: #selector(trackpadSettings))
        system.bezelStyle = .rounded
        system.sizeToFit()
        system.setFrameOrigin(NSPoint(x: 12, y: 45))
        trackpad.addSubview(system)
        let tabs = NSTabView(frame: NSRect(x: 0, y: 0, width: 515, height: 456))
        func tab(_ title: String, _ content: NSView) {
            let item = NSTabViewItem(identifier: title)
            item.label = title
            let container = NSView(frame: NSRect(origin: .zero, size: tabs.contentRect.size))
            content.setFrameOrigin(NSPoint(x: max(0, (container.bounds.width - content.frame.width) / 2),
                                           y: max(0, (container.bounds.height - content.frame.height) / 2)))
            container.addSubview(content)
            item.view = container
            tabs.addTabViewItem(item)
        }
        tab(tr("General", "Основные"), box)
        tab(tr("Appearance", "Оформление"), appearance)
        tab("Liquid Glass", glass)
        tab(tr("Hidden apps", "Скрытые"), visibility)
        tab(tr("Trackpad", "Трекпад"), trackpad)
        dialog.accessoryView = tabs
        dialog.addButton(withTitle: tr("Save", "Сохранить"))
        dialog.addButton(withTitle: tr("Cancel", "Отменить")).keyEquivalent = "\u{1b}"
        guard owner.pad.runDialog(dialog) == .alertFirstButtonReturn else { return }
        owner.pad.applyLayoutOptions(grid: appearance.grid, hidden: visibility.hiddenIDs)
        if glass.theme != owner.pad.glass {
            glass.theme.save()
            owner.pad.applyGlass(glass.theme)
            owner.pad.rebuild()
        }
        appearance.applyBackground(to: owner.pad)
        if wasWatching != (downloads.state == .on) {
            UserDefaults.standard.set(downloads.state == .on, forKey: "watchDownloads")
            owner.installs.observeDownloads()
            owner.rescan()
        }
        UserDefaults.standard.set(badges.state == .on, forKey: "dockBadges")
        if owner.visible { owner.dockBadges.start(on: owner.pad) }
        UserDefaults.standard.set(indices[key.indexOfSelectedItem], forKey: "shortcut")
        UserDefaults.standard.set(f4.state == .on, forKey: "openWithF4")
        UserDefaults.standard.set(corner.indexOfSelectedItem, forKey: "corner")
        UserDefaults.standard.set(gesture.state == .on, forKey: "pinch")
        configure()
        if (registered == .enabled) != (login.state == .on) {
            LoginItem.change(login.state == .on, for: owner)
        }
    }
}
