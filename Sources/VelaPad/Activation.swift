import AppKit
import Carbon.HIToolbox
import PadCore
import ServiceManagement

@MainActor final class Activation {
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

    private var shortcutIndex: Int { UserDefaults.standard.integer(forKey: "shortcut") }
    private var cornerIndex: Int { UserDefaults.standard.integer(forKey: "corner") }
    private var gestures: Bool { UserDefaults.standard.bool(forKey: "pinch") }

    func start(_ app: App) {
        owner = app
        UserDefaults.standard.register(defaults: ["pinch": true])
        watchWorkspace()
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context -> OSStatus in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr, key.signature == 0x56454C41, key.id == 1 else {
                return OSStatus(eventNotHandledErr)
            }
            let controller = Unmanaged<Activation>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { controller.owner?.toggle() }
            return noErr
        }, 1, &type, context, &handler)
        configure()
    }

    func stop() {
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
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
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
        let index = Self.shortcuts.indices.contains(shortcutIndex) ? shortcutIndex : 0
        let shortcut = Self.shortcuts[index]
        if shortcut.key >= 0 {
            let code = RegisterEventHotKey(UInt32(shortcut.key), UInt32(shortcut.modifiers),
                                           EventHotKeyID(signature: 0x56454C41, id: 1),
                                           GetApplicationEventTarget(), 0, &hotKey)
            if code != noErr || handler == nil {
                owner?.pad.alert(tr("Shortcut unavailable. Choose another in VelaPad settings.",
                                    "Сочетание занято или недоступно. Выберите другое в настройках VelaPad."))
            }
        }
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
            owner.dismiss()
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

    func settings() {
        guard let owner, !owner.pad.inDialog else { return }
        owner.pad.inDialog = true
        defer {
            gestureFeedback = nil
            owner.pad.inDialog = false
        }
        NSApp.unhide(nil)
        NSApp.activate()
        let dialog = NSAlert()
        dialog.messageText = tr("VelaPad Settings", "Настройки VelaPad")
        dialog.informativeText = tr("Use the Dock or a shortcut to show or hide your apps.",
                                   "Открывайте и закрывайте меню значком в Dock или с клавиатуры.")
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 364, height: 272))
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
        let key = popup(tr("Shortcut", "Клавиши"), Self.shortcuts.map(\.name), shortcutIndex, y: 208)
        let corner = popup(tr("Hot corner", "Активный угол"), Self.corners, cornerIndex, y: 173)
        let login = NSButton(checkboxWithTitle: tr("Open at login", "Запускать при входе"), target: nil, action: nil)
        login.frame = NSRect(x: 0, y: 139, width: 364, height: 24)
        let registered = SMAppService.mainApp.status == .enabled
        login.state = registered ? .on : .off
        box.addSubview(login)
        let gesture = NSButton(checkboxWithTitle: tr("Four-finger pinch and spread",
                                                "Сведение и разведение четырёх пальцев"), target: nil, action: nil)
        gesture.frame = NSRect(x: 0, y: 111, width: 364, height: 24)
        gesture.state = gestures ? .on : .off
        box.addSubview(gesture)
        let mode = !gestures ? tr("Gesture off", "Жест выключен") : Trackpad.shared.running
            ? tr("Trackpad connected", "Трекпад подключён") : tr("AppKit fallback", "Резервный режим AppKit")
        let feedback = NSTextField(labelWithString: mode)
        feedback.font = .systemFont(ofSize: 13, weight: .semibold)
        feedback.frame = NSRect(x: 18, y: 80, width: 346, height: 22)
        box.addSubview(feedback)
        gestureFeedback = feedback
        let hint = NSTextField(wrappingLabelWithString: tr(
            "Test here with your thumb and three fingers. The status above will change without closing this window. Outside settings, pinch opens the grid and spreading closes it.",
            "Для проверки сведите большой и три других пальца, затем разведите их. Строка выше покажет распознанный жест. Вне настроек сведение открывает сетку, а разведение закрывает её."))
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 12)
        hint.frame = NSRect(x: 18, y: 0, width: 346, height: 76)
        box.addSubview(hint)
        dialog.accessoryView = box
        dialog.addButton(withTitle: tr("Save", "Сохранить"))
        dialog.addButton(withTitle: tr("Cancel", "Отменить"))
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        UserDefaults.standard.set(badges.state == .on, forKey: "dockBadges")
        if owner.visible { owner.dockBadges.start(on: owner.pad) }
        UserDefaults.standard.set(key.indexOfSelectedItem, forKey: "shortcut")
        UserDefaults.standard.set(corner.indexOfSelectedItem, forKey: "corner")
        UserDefaults.standard.set(gesture.state == .on, forKey: "pinch")
        configure()
        if registered != (login.state == .on) {
            do {
                if registered { try SMAppService.mainApp.unregister() }
                else { try SMAppService.mainApp.register() }
                if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            } catch { owner.pad.alert(error.localizedDescription) }
        }
    }
}
