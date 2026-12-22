import AppKit

extension SmokeCheck {
    /// Measure synchronous main-thread work in a hidden window. No user layout writes.
    static func benchmark() {
        let clock = { ProcessInfo.processInfo.systemUptime }
        let start = clock()
        let library = Catalog.scan()
        let scan = clock() - start
        let frame = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let window = PadWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let pad = LauncherView(frame: frame)
        pad.storeURL = nil
        window.contentView = pad
        window.pad = pad
        if let (_, legacy) = try? Catalog.legacyLayout(for: library) { pad.layoutState.board = legacy }
        pad.apply(library)
        pad.layoutSubtreeIfNeeded()
        let pageCount = pad.pageCount
        print("apps=\(library.count) pages=\(pageCount) display=\(Int(frame.width))x\(Int(frame.height)) scan=\(Int(scan * 1000))ms")
        func measure(_ label: String, _ block: (Int) -> Void) {
            var samples = [Double]()
            for i in 0..<41 {
                let t = clock()
                autoreleasepool { block(i) }
                let duration = (clock() - t) * 1000
                if i > 0 { samples.append(duration) }
            }
            samples.sort()
            print(String(format: "%@ median %.3f ms · p95 %.3f ms", label, samples[20], samples[37]))
        }
        measure("prepare") { _ in pad.prepare() }
        if pageCount > 1 {
            measure("turn") { i in pad.turn(to: (i+1) % pageCount) }
            pad.turn(to: 0)
            measure("swipe start + cancel") { _ in
                pad.followSwipe(delta: -85, time: 0.1)
                pad.finishSwipe(at: 0.12, cancelled: true)
            }
        }
        measure("search input") { i in
            pad.search.stringValue = ["a","ap","app","ap","a",""][i % 6]
            pad.searchChanged()
        }
    }
}
