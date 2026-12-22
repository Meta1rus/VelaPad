import AppKit

/// Exercise the UI one display callback at a time. This measures delivery on
/// the main run loop, not the number of frames actually scanned out by the panel.
@MainActor final class RefreshCheck: NSObject {
    private let app: App
    private let maximum: Int
    private let folder: String?
    private let stages = ["baseline", "swipe", "vertical", "edit", "search", "folder", "reopen"]
    private var stage = 0
    private var step = -1
    private var started = 0.0
    private var previous = 0.0
    private var position: CGFloat = 0
    private var samples = [Double]()
    private var lastPaints = 0
    private var synchronous = 0.0
    private var longFrames: [String] = []

    private init(_ app: App, screen: NSScreen) {
        self.app = app
        maximum = max(1, screen.maximumFramesPerSecond)
        folder = app.pad.layoutState.board.tiles.first(where: { $0.isFolder })?.id
    }

    static func start(_ app: App) {
        precondition(app.pad.storeURL == nil)
        if CommandLine.arguments.contains("--current-grid"), let saved = try? SavedLayout.read() {
            app.pad.layoutState = saved
        }
        app.pad.apply(Catalog.scan())
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            guard let screen = app.window.screen ?? NSScreen.main else { exit(1) }
            app.present()
            let check = RefreshCheck(app, screen: screen)
            let link = screen.displayLink(target: check, selector: #selector(tick(_:)))
            let rate = Float(check.maximum)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
            link.add(to: .main, forMode: .common)
            print("display max=\(check.maximum)Hz · target=\(1000.0 / Double(check.maximum))ms")
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { print("FAIL · display timed out"); exit(1) }
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        defer { synchronous = (CACurrentMediaTime() - now) * 1000 }
        if started == 0 { previous = now; started = now; lastPaints = TileView.paintCount; return }
        let elapsed = now - started
        let pad = app.pad
        let duration = 0.72
        samples.append((now - previous) * 1000)
        if now - previous > 1.5 / Double(maximum) {
            longFrames.append(String(format: "step %d: %.1f ms, input %.1f, %d redraws",
                             step, samples.last!, synchronous, TileView.paintCount - lastPaints))
        }
        lastPaints = TileView.paintCount
        previous = now
        if elapsed >= duration {
            let ordered = samples.sorted()
            let late = ordered.filter { $0 > 1500 / Double(maximum) }.count
            let p95 = ordered[Int(ceil(0.95 * Double(ordered.count))) - 1]
            print(stages[stage], String(format: "callbacks/s=%.1f p95=%.2f ms max=%.2f ms long=%d/%d",
                Double(samples.count) / elapsed, p95, ordered.last!, late, samples.count))
            if !longFrames.isEmpty { print(longFrames.prefix(8).joined(separator: " · ")) }
            longFrames.removeAll(keepingCapacity: true)
            pad.resetSlide()
            pad.pinnedEdit = false
            if pad.searching { pad.clearSearch(); pad.rebuild() }
            if pad.folderID != nil { pad.closeFolder() }
            stage += 1
            samples.removeAll(keepingCapacity: true)
            step = -1
            position = 0
            started = now
            if stage == stages.count {
                link.invalidate()
                app.dismiss(deactivate: false)
                precondition(pad.storeURL == nil)
                fflush(stdout)
                exit(0)
            }
            return
        }
        let t = elapsed / duration
        switch stages[stage] {
        case "swipe", "vertical", "edit":
            if stages[stage] == "edit" && !pad.pinnedEdit { pad.pinnedEdit = true }
            let next: CGFloat = (pad.activePage + 1 < pad.pageCount ? -1 : 1) * 240 * (1 - cos(2 * .pi * t))
            pad.followSwipe(delta: next - position, time: now, axis: stages[stage] == "vertical" ? .vertical : .horizontal)
            position = next
        case "search":
            let inputs = ["a","ap","app","ap","a","","m","ma","mac","ma","m",""]
            let index = min(inputs.count - 1, Int(t * Double(inputs.count)))
            if step != index {
                step = index
                pad.search.stringValue = inputs[index]
                pad.searchChanged()
            }
        case "folder":
            if let folder, step == -1 { pad.openFolder(folder); step = 0 }
            if step == 0 && t >= 0.5 { pad.closeFolder(); step = 1 }
        case "reopen":
            if step == -1 { app.dismiss(deactivate: false, animated: true); step = 0 }
            if step == 0 && t >= 0.3 { app.present(); step = 1 }
        default: break
        }
    }
}
