import AppKit

extension SmokeCheck {
    /// Time the work submitted to Core Animation, including drawing the actual
    /// Retina layers. This is a main-thread benchmark, not a display FPS meter.
    static func measureDrawing(_ app: App) {
        let pad = app.pad
        let list = Catalog.scan()
        precondition(pad.storeURL == nil)
        if CommandLine.arguments.contains("--current-grid"), let saved = try? SavedLayout.read() {
            pad.layoutState = saved
        } else if let (_, legacy) = try? Catalog.legacyLayout(for: list) {
            pad.layoutState.board = legacy
        }
        pad.apply(list)
        func frame(_ block: () -> Void) -> Double {
            let t = ProcessInfo.processInfo.systemUptime
            autoreleasepool {
                block()
                app.window.contentView?.layoutSubtreeIfNeeded()
                app.window.displayIfNeeded()
                CATransaction.flush()
            }
            return (ProcessInfo.processInfo.systemUptime - t) * 1000
        }
        func report(_ label: String, _ times: [Double]) {
            let ordered = times.sorted()
            guard !times.isEmpty else { return }
            let median = (ordered[(ordered.count - 1) / 2] + ordered[ordered.count / 2]) / 2
            print(String(format: "%@ n=%d median %.2f ms · max %.2f ms", label, times.count,
                         median, ordered.last!))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            report("show grid", [frame { app.present() }])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                let pages = pad.pageCount
                print("apps=\(list.count) pages=\(pages) window=\(app.window.frame.size)")
                let tiles = pad.deck.subviews.compactMap { $0 as? TileView }
                let active = Set(pad.cells.map(\.tile.id))
                for tile in tiles where !active.contains(tile.tile.id) {
                    precondition(tile.alphaValue == 0 && !tile.isAccessibilityElement())
                    precondition(tile.hitTest(tile.frame.origin) == nil)
                }
                print("prepared hidden tiles=\(tiles.count - active.count)")
                let shared = tiles.compactMap { tile in
                    tile.layer?.sublayers?.first { $0.name == "thumbnail" }
                }
                precondition(shared.allSatisfy { $0.contents != nil && $0.bounds.width > 0 })
                print("shared icon images=\(shared.count)")
                report("first page visits", (1..<pages).map { i in frame { pad.activePage = i; pad.rebuild() } })
                report("page revisits", (0..<12).map { i in frame { pad.activePage = i % pages; pad.rebuild() } })
                report("search changes", ["a","ap","app","ap","a","","m","ma","mac","ma","m",""].map { s in
                    frame { pad.search.stringValue = s; pad.searchChanged() }
                })
                report("prepare again", (0..<8).map { _ in frame { pad.prepare() } })
                if pages > 1 {
                    if pages >= 3 { _ = frame { pad.activePage = 1; pad.rebuild() } }
                    let start = pad.activePage
                    let delta: CGFloat = start < pages - 1 ? -85 : 85
                    var previews = [Double]()
                    for _ in 0..<8 {
                        previews.append(frame { pad.followSwipe(delta: delta, time: 0.1) })
                        precondition(pad.slide?.destination == start + (delta > 0 ? -1 : 1))
                        _ = frame { pad.resetSlide() }
                        precondition(pad.activePage == start)
                    }
                    report("swipe previews", previews)
                    let sign: CGFloat = delta > 0 ? 1 : -1
                    // This loop measures enqueueing only. Use --check-refresh
                    // to drive a full swipe over actual display-link callbacks.
                    report("swipe input queued", (1...24).map { i in frame {
                        pad.followSwipe(delta: sign * (i > 12 ? -11.9 : 13.1), time: Double(i) / 120)
                    } })
                    _ = frame { pad.resetSlide() }
                    precondition(pad.activePage == start)
                    report("toggle editing", (0..<8).map { _ in frame { pad.pinnedEdit.toggle() } })
                    _ = frame { pad.pinnedEdit = true }
                    var editPreviews = [Double]()
                    for _ in 0..<6 {
                        editPreviews.append(frame { pad.followSwipe(delta: delta * 0.6, time: 0.1) })
                        _ = frame { pad.resetSlide() }
                    }
                    report("edit previews", editPreviews)
                    if let key = CommandLine.arguments.firstIndex(of: "--frames"),
                       let path = CommandLine.arguments.dropFirst(key + 1).first {
                        for (name, dx) in [("center", 0.0), ("nudge", -51.0), ("forward", -300.0), ("back", 300.0)] {
                            _ = frame { pad.followSwipe(delta: dx, time: 0.1) }
                            exportLayers(pad, to: URL(fileURLWithPath: path).appending(path: name + ".png"))
                            pad.resetSlide()
                        }
                        _ = frame { pad.followSwipe(delta: -250, time: 0.1, axis: .vertical) }
                        exportLayers(pad, to: URL(fileURLWithPath: path).appending(path: "vertical.png"))
                        pad.resetSlide()
                    }
                    _ = frame { pad.followSwipe(delta: delta * 0.6, time: 0.1) }
                    print("horizontal clip inset=\(pad.viewport.frame.minX) pt")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
                        print("interrupted gesture centered=\(pad.slide == nil && pad.pageOffset == 0 && pad.deck.frame == pad.viewport.bounds && pad.activePage == start)")
                        app.dismiss()
                        fflush(stdout)
                        exit(0)
                    }
                    return
                }
                app.dismiss()
                fflush(stdout)
                exit(0)
            }
        }
    }

    // Explicit, local-only diagnostic. Capture the launcher's own layer tree
    // with its transforms and masks, without reading any other window.
    private static func exportLayers(_ pad: LauncherView, to file: URL) {
        let scale = min(1, 1420 / pad.bounds.width)
        let size = pad.bounds.size
        guard let layer = pad.layer, let context = CGContext(data: nil,
            width: Int(ceil(size.width * scale)), height: Int(ceil(size.height * scale)),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: scale, y: -scale)
        layer.render(in: context)
        guard let image = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { exit(1) }
        do { try data.write(to: file, options: .withoutOverwriting) }
        catch { print("FAIL · unable to write a new frame"); exit(1) }
    }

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
            print(String(format: "%@ median %.3f ms · p95 %.3f ms", label, (samples[19] + samples[20]) / 2, samples[37]))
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
