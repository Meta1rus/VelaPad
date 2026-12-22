import AppKit
import ApplicationServices
import PadCore

// Off by default. Only the Dock's application items are queried, and only while visible.
// No authorisation prompt is triggered and no status text is saved.
@MainActor final class DockBadges {
    private var timer: Timer?
    private var reading = false
    private var generation = 0

    func start(on pad: LauncherView) {
        stop(on: pad)
        guard UserDefaults.standard.bool(forKey: "dockBadges"), AXIsProcessTrusted() else { return }
        read(for: pad)
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self, weak pad] _ in
            MainActor.assumeIsolated {
                if let pad { self?.read(for: pad) }
            }
        }
    }

    func stop(on pad: LauncherView) {
        generation += 1
        timer?.invalidate()
        timer = nil
        pad.badges = [:]
    }

    private func read(for pad: LauncherView) {
        guard !reading else { return }
        guard AXIsProcessTrusted(), let dock = NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            stop(on: pad)
            return
        }
        let pid = dock.processIdentifier
        reading = true
        let cycle = generation
        let known = pad.apps.values.map { ($0.id, $0.url) }
        DispatchQueue.global(qos: .utility).async { [weak self, weak pad] in
            let status = Self.counts(pid)
            var found: [String: String] = [:]
            for (id, url) in known {
                found[id] = status[url.path] ?? status[url.resolvingSymlinksInPath().path]
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.reading = false
                if cycle == self.generation { pad?.badges = found }
            }
        }
    }

    private nonisolated static func counts(_ pid: pid_t) -> [String: String] {
        func attribute(_ item: AXUIElement, _ key: String) -> AnyObject? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(item, key as CFString, &value) == .success else { return nil }
            return value
        }
        let dock = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(dock, 0.25)
        var result: [String: String] = [:]
        for list in attribute(dock, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            guard attribute(list, kAXRoleAttribute) as? String == kAXListRole else { continue }
            for item in attribute(list, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                guard attribute(item, kAXSubroleAttribute) as? String == kAXApplicationDockItemSubrole,
                      let status = attribute(item, "AXStatusLabel") as? String, !status.isEmpty,
                      let url = attribute(item, kAXURLAttribute) as? URL, url.isFileURL else { continue }
                result[url.path] = Badge.display([status])
            }
        }
        return result
    }
}
