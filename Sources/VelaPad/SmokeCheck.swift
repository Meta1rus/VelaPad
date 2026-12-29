import AppKit
import Carbon.HIToolbox
import PadCore

// Run without activating the window, touching the user's layout or opening any application.
@MainActor enum SmokeCheck {
    static func checkDockDrag(_ view: LauncherView) {
        let window = view.window!
        let original = view.layoutState
        let safe = view.safe
        let priorAlpha = window.alphaValue
        let app = view.apps.values.first!
        let proxy = NSImageView(frame: NSRect(x: 0, y: 0, width: 96, height: 96))
        proxy.image = view.cache.image(app)
        precondition(view.applicationDragItem(for: "folder", proxy: proxy) == nil)
        let item = view.applicationDragItem(for: app.id, proxy: proxy)!
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        precondition(board.writeObjects([item.item as! NSPasteboardWriting]))
        let url = board.string(forType: .fileURL).flatMap { URL(string: $0) }
        precondition(url?.isFileURL == true && url?.path == app.url.path)
        let size = view.bounds
        for inset: CGFloat in [0, 76] {
            for edge: DockEdge in [.left, .right, .bottom] {
                view.safe = NSEdgeInsets(top: 28, left: edge == .left ? inset : 0,
                                         bottom: edge == .bottom ? inset : 8, right: edge == .right ? inset : 0)
                if inset > 0 { precondition(DockEdge.current(view.safe) == edge) }
                view.drag = DragState(source: app.id, initialPage: original.page, dockEdge: edge)
                let area = edge.gridArea(size, safe: view.safe)
                precondition(!view.nearDock(NSPoint(x: area.midX, y: area.midY)))
                let approach = NSPoint(x: edge == .left ? inset + 5 : edge == .right ? size.width - inset - 5 : area.midX,
                                       y: edge == .bottom ? size.height - inset - 5 : area.midY)
                precondition(view.nearDock(approach))
                view.revealDock(true)
                precondition(window.ignoresMouseEvents && window.alphaValue < 0.1)
                view.revealDock(false)
                precondition(!window.ignoresMouseEvents && window.alphaValue == priorAlpha)
                view.revealDock(true)
                view.finishSystemDrag(inset == 0 ? [] : .link)
                precondition(view.drag.source == nil && !window.ignoresMouseEvents && window.alphaValue == priorAlpha)
                precondition(view.layoutState == original)
            }
        }
        view.safe = safe
        view.rebuild()
        // The last event of a very fast drag may be mouse-up at the Dock,
        // without an intervening drag event to start a native session.
        view.drag = DragState(source: app.id, initialPage: original.page, proxy: proxy)
        let release = NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: size.midX, y: 1),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 0)!
        view.finishLocalDrag(release)
        precondition(view.layoutState == original && view.drag.source == nil)
        print("PASS · Dock app file URL · all edges · auto-hide · return, cancel and link keep the layout")
    }

    // Send only to our own Carbon target. Never synthesize keystrokes in another app.
    static func f4Window(_ app: App) {
        app.activation.installKeyHandler()
        guard app.activation.registerF4() else {
            print("F4 unavailable. Check for another instance of VelaPad.")
            exit(1)
        }
        app.pad.apply(Catalog.scan())
        func press() {
            var event: EventRef?
            var key = EventHotKeyID(signature: 0x56454C41, id: 2)
            let status = CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed),
                                     GetCurrentEventTime(), 0, &event)
            guard status == noErr, let event else { exit(1) }
            defer { ReleaseEvent(event) }
            guard SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    MemoryLayout<EventHotKeyID>.size, &key) == noErr,
                  SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr else { exit(1) }
        }
        press()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            guard app.visible && app.window.isVisible else { exit(1) }
            press()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                guard !app.visible && !app.window.isVisible else { exit(1) }
                app.activation.stop()
                print("PASS · F4 registered · local hot key event opened and closed the window")
                exit(0)
            }
        }
    }

    static func run(export: String?) throws {
        precondition(Activation.primaryIndices == [0, 2, 3, 4])
        precondition(Activation.primaryIndex(1) == 4 && Activation.primaryIndex(99) == 0)
        for i in Activation.primaryIndices { precondition(Activation.primaryIndex(i) == i) }
        print("PASS · independent F4 · other shortcut preferences preserved")
        try downloadFixture()
        try backgroundFixture()
        let apps = Catalog.scan()
        print("Apple app browser gesture · " + (Activation.appleAppGesture.map { $0 ? "on" : "off" } ?? "unknown"))
        let window = PadWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900),
                               styleMask: [.borderless], backing: .buffered, defer: false)
        let view = LauncherView(frame: window.frame)
        view.storeURL = nil
        window.contentView = view
        window.pad = view
        view.apply(apps)
        window.contentView?.layoutSubtreeIfNeeded()
        let initial = view.layoutState
        let board = initial.board
        var marks = SavedLayout()
        let fresh = Application(id: "test.fresh", url: URL(fileURLWithPath: "/Applications/Test.app"),
                                name: "Test", aliases: [], category: "", store: true)
        marks.markInstalls([fresh], running: [])
        precondition(marks.newInstalls == nil)
        marks.board.reconcile(["existing"])
        marks.markInstalls([fresh], running: [])
        precondition(marks.newInstalls == [fresh.id])
        marks.board.reconcile(["existing", fresh.id])
        let encoded = try JSONEncoder().encode(marks)
        marks = try JSONDecoder().decode(SavedLayout.self, from: encoded)
        precondition(marks.markOpened(fresh.id) && !marks.markOpened(fresh.id))
        marks.markInstalls([fresh], running: [])
        precondition(marks.newInstalls == nil)
        print("PASS · new App Store markers · persistence · first open")
        if let calendar = view.apps["com.apple.iCal"] {
            print("Calendar → " + calendar.name)
        }
        if FileManager.default.fileExists(atPath: "/Applications/Safari.app") {
            precondition(view.apps["com.apple.Safari"] != nil, "System browser missing")
        }
        precondition(!apps.isEmpty && Set(board.allIDs) == Set(apps.map(\.id)))
        precondition(view.cells.count == board.pages.first?.count)
        try snapshot(view, to: export, name: "grid")
        try checkGridOptions(view)
        checkGlass(view)
        checkDockDrag(view)
        if let app = apps.first {
            let original = view.layoutState
            view.setHidden([app.id])
            view.apply(apps)
            precondition(!view.index.contains { $0.id == app.id } && view.apps[app.id] != nil)
            precondition(!view.layoutState.board.allIDs.contains(app.id))
            let options = VisibilityOptions(pad: view)
            options.filter(app.name)
            precondition(options.hiddenIDs == [app.id])
            options.showAll()
            view.setHidden(options.hiddenIDs)
            precondition(view.layoutState == original)
            view.setHidden([app.id])
            view.undoChange()
            precondition(view.layoutState == original)
            print("PASS · hidden apps stay installed, survive rescans, leave search and return through settings")
        }
        let operation = Progress(totalUnitCount: 100)
        operation.fileURL = URL(fileURLWithPath: "/Applications/VelaPad-Check.app")
        operation.completedUnitCount = 37
        operation.isPausable = true
        view.showTransfers([operation])
        precondition(view.pending.count == 1 && view.layoutState == initial)
        let downloading = Tile(view.pending.keys.first!)
        view.activate(downloading)
        precondition(operation.isPaused)
        view.activate(downloading)
        precondition(!operation.isPaused)
        view.showTransfers([])
        precondition(view.pending.isEmpty && view.layoutState == initial)
        if view.pageCount > 1 {
            try checkPageEdges(view, export: export)
            checkWheel(view)
            let first = view.cells[0]
            view.prepare()
            precondition(view.cells[0] === first)
            first.prepareArtwork()
            let paints = TileView.paintCount
            first.selected = true
            first.dropTarget = true
            first.editing = true
            first.prepareArtwork()
            first.editing = false
            first.dropTarget = false
            first.selected = false
            first.prepareArtwork()
            precondition(TileView.paintCount == paints)
            view.refreshIcons()
            first.prepareArtwork()
            precondition(TileView.paintCount == paints + 1)
            print("PASS · selection, drop target and editing reuse artwork · explicit refresh repaints")
            view.followSwipe(delta: -260, time: 0.1)
            precondition(view.activePage == 0 && view.pageOffset < 0)
            let next = view.slide!.preview[0]
            precondition(next.superview === view.deck && next.alphaValue == 1)
            let pixels = view.pageOffset * window.backingScaleFactor
            precondition(abs(pixels.rounded() - pixels) < 0.001)
            precondition(next.frame.minX >= view.viewport.bounds.width)
            precondition(next.frame.offsetBy(dx: view.pageOffset, dy: 0).intersects(view.viewport.bounds))
            view.followSwipe(delta: 380, time: 0.12)
            precondition(view.slide?.preview.isEmpty == true && next.alphaValue == 0)
            precondition(view.deck.bounds == view.viewport.bounds && view.pageOffset > 0)
            view.finishSwipe(at: 0.15, cancelled: true)
            precondition(view.activePage == 0 && view.slide == nil && view.deck.frame.minX == 0)
            view.followSwipe(delta: -290, time: 1)
            view.finishSwipe(at: 1.1, cancelled: false)
            precondition(view.activePage == 1 && view.slide == nil)
            precondition(view.cells.first === next && next.frame == view.frameForSlot(0))
            precondition(first.alphaValue == 0 && first.hitTest(first.frame.origin) == nil)
            view.followSwipe(delta: 290, time: 1.2)
            precondition(view.slide?.preview.first === first && first.frame.maxX < 0)
            let left = view.viewport.convert(first.bounds, from: first)
            let right = view.viewport.convert(next.bounds, from: next)
            precondition(abs((right.minX - left.minX) - view.viewport.bounds.width) < 0.5)
            precondition(right.minX + view.pageOffset > view.frameForSlot(0).minX)
            view.finishSwipe(at: 1.3, cancelled: false)
            precondition(view.deck.frame == view.viewport.bounds && view.deck.bounds == view.viewport.bounds)
            precondition(view.activePage == 0 && view.slide == nil && next.alphaValue == 0)
            precondition(view.cells[0] === first && first.alphaValue == 1)
            print("PASS · cached swipe previews · reverse at edge · cancel · settle both ways")
            let arrow = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                         timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                         characters: "", charactersIgnoringModifiers: "", isARepeat: false,
                                         keyCode: 124)!
            view.followSwipe(delta: -51, time: 2)
            view.optionDown = true
            precondition(view.slide?.preview.first?.editing == true)
            window.sendEvent(arrow)
            precondition(view.activePage == 1 && view.slide == nil && view.deck.frame == view.viewport.bounds)
            view.optionDown = false
            view.turn(to: 0)
            view.moveSelection(1)
            view.moveSelection(1)
            precondition(view.selected == 1)
            view.selected = nil
        }
        if let folder = board.tiles.first(where: { $0.isFolder }) {
            view.openFolder(folder.id)
            precondition(view.cells.first?.tile.id == folder.children.first)
            try snapshot(view, to: export, name: "folder")
            view.closeFolder()
            if let target = view.cells.first(where: { $0.tile.id == folder.id }),
               let source = view.cells.first(where: { !$0.tile.isFolder }) {
                let id = source.tile.id
                func pointer(_ type: NSEvent.EventType, _ cell: TileView, leading: Bool = false) -> NSEvent {
                    let frame = cell.convert(cell.iconFrame, to: nil)
                    let point = NSPoint(x: leading ? frame.minX : frame.midX, y: frame.midY)
                    return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                        timestamp: 0, windowNumber: window.windowNumber, context: nil,
                        eventNumber: 1, clickCount: 1, pressure: 1)!
                }
                let hover = pointer(.leftMouseDragged, target)
                for cancel in [true, false] {
                    view.beginDrag(view.cells.first(where: { $0.tile.id == id })!, event: hover)
                    precondition(view.drag.hoverTimer != nil)
                    view.drag.hoverTimer?.fire()
                    precondition(view.folderID == folder.id && view.layoutState == initial)
                    if cancel {
                        view.finishLocalDrag(nil)
                    } else {
                        view.finishLocalDrag(pointer(.leftMouseUp, view.cells[0], leading: true))
                        precondition(view.layoutState.board.tile(folder.id)?.children.first == id)
                        view.undoChange()
                    }
                    precondition(view.folderID == nil && view.layoutState == initial)
                }
                print("PASS · hover to open folder · cancel · drop into first slot · undo")
            }
        }
        if let sample = apps.first {
            view.setLabel(sample.id, to: "   Мой ярлык   ")
            precondition(view.label(for: sample) == "Мой ярлык")
            view.search.stringValue = "Мой ярлык"
            view.searchChanged()
            precondition(view.cells.first?.label == "Мой ярлык")
            view.search.stringValue = sample.name
            view.searchChanged()
            precondition(view.cells.contains(where: { $0.tile.id == sample.id && $0.label == "Мой ярлык" }))
            let data = try JSONEncoder().encode(view.layoutState)
            let decoded = try JSONDecoder().decode(SavedLayout.self, from: data)
            precondition(decoded.labels?[sample.id] == "Мой ярлык")
            view.undoChange()
            precondition(view.label(for: sample) == sample.name && view.layoutState == initial)
            view.setLabel(sample.id, to: "Test")
            view.setLabel(sample.id, to: "")
            precondition(view.layoutState.labels == nil)
            print("PASS · local app name · search by both names · persistence · undo · reset")
            view.search.stringValue = sample.name
            view.searchChanged()
            precondition(view.cells.first?.label == sample.name)
            view.clearSearch()
            view.rebuild()
        }
        let singles = board.tiles.filter { !$0.isFolder }
        if singles.count > Board.capacity {
            var large = board
            let f = large.group(singles[1].id, onto: singles[0].id, title: "Test")!
            for tile in singles[2...Board.capacity] { large.group(tile.id, onto: f, title: "") }
            view.layoutState.board = large
            view.openFolder(f)
            precondition(view.pageCount == 2 && view.cells.count == Board.capacity)
            view.turn(to: 1)
            precondition(view.cells.count == 1 && view.cells[0].tile.id == singles[Board.capacity].id)
            view.closeFolder()
            view.layoutState = initial
            view.rebuild()
            print("PASS · 35 icons on the first folder page and one on the second")
        }
        if singles.count > 1 {
            let a = singles[0].id, b = singles[1].id
            view.drag.target = b
            view.commitDrop(a)
            precondition(view.folderID != nil && view.cells.count == 2 && view.rows == 2)
            view.titleField.stringValue = "Test"
            view.finishRename()
            precondition(view.layoutState.board.tile(a)?.title == "Test")
            view.drag.outsideFolder = true
            view.commitDrop(a)
            precondition(view.folderID == nil && view.layoutState.board.tile(a)?.id == a)
        }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("VelaPad-\(UUID()).json")
        try view.layoutState.write(at: temp)
        defer { try? FileManager.default.removeItem(at: temp) }
        let saved = try SavedLayout.read(at: temp)
        precondition(saved == view.layoutState)
        let scratch = FileManager.default.temporaryDirectory.appending(path: "VelaPad-\(UUID())")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = scratch.appending(path: "Layout.json")
        view.storeURL = store
        var changed = saved.board
        if changed.tiles.count > 1 {
            changed.move(changed.tiles.last!.id, page: 0, slot: 0)
            try view.replaceGrid(changed, page: 0, backup: true)
            let copy = try SavedLayout.read(at: SavedLayout.latestBackup(for: store)!)
            let after = try SavedLayout.read(at: store)
            precondition(copy == saved && after.board == changed)
            view.undoChange()
            let restored = try SavedLayout.read(at: store)
            precondition(restored == saved)
            print("PASS · temporary layout import · backup · undo")
        }
        print("PASS · \(apps.count) apps · \(board.pages.count) pages · swipe and cancel · keys · transfers · search · group · rename · extract · persistence")
    }

    private static func checkWheel(_ view: LauncherView) {
        let old = view.layoutState
        let first = view.activePage
        func wheel(_ y: CGFloat, _ time: TimeInterval) {
            view.scrollInput(dx: 0, dy: y, precise: false, phase: [], momentum: [], now: time)
        }
        wheel(-3, 5)
        precondition(view.activePage == first + 1)
        wheel(-1, 5.005)
        precondition(view.activePage == first + 1)
        wheel(1, 5.03)
        precondition(view.activePage == first)
        view.followSwipe(delta: -280, time: 6, axis: .vertical)
        precondition(view.slide?.axis == .vertical && view.pageOffset < 0)
        precondition(view.slide!.preview[0].frame.minY >= view.viewport.bounds.height)
        view.finishSwipe(at: 6.05, cancelled: false)
        precondition(view.activePage == first + 1)
        view.scrollInput(dx: 0, dy: -90, precise: true, phase: [], momentum: .changed, now: 6.06)
        precondition(view.activePage == first + 1)
        view.followSwipe(delta: 280, time: 7, axis: .vertical)
        view.finishSwipe(at: 7.07, cancelled: false)
        precondition(view.layoutState == old && view.deck.frame == view.viewport.bounds)
        precondition(CATransform3DIsIdentity(view.pageTrack.layer!.sublayerTransform))
        precondition(view.viewport.layer?.mask == nil)
        view.prepare()
        print("PASS · wheel down, burst, reverse, vertical preview, momentum and return")
    }

    private static func checkGlass(_ view: LauncherView) {
        let initialTheme = view.glass
        let state = view.layoutState
        let saved = GlassTheme.saved
        let options = GlassOptions(theme: GlassTheme())
        let slider = options.subviews.compactMap { $0 as? NSSlider }.last!
        slider.integerValue = 15
        slider.sendAction(slider.action, to: slider.target)
        precondition(options.theme.roundness == 15)
        let buttons = options.subviews.compactMap { $0 as? NSButton }
        buttons.first { $0.toolTip == tr("Mint", "Мятный") }!.performClick(nil)
        buttons.first { $0.title == tr("Folders", "Папки") }!.performClick(nil)
        precondition(options.theme.tint == .mint && !options.theme.uses(.folders))
        let segmented = options.subviews.compactMap { $0 as? NSSegmentedControl }.first!
        segmented.selectedSegment = 2
        segmented.sendAction(segmented.action, to: segmented.target)
        precondition(options.theme.style == .classic && !slider.isEnabled)
        options.resetGlass()
        precondition(options.theme == GlassTheme() && slider.isEnabled)
        precondition(saved == GlassTheme.saved && view.glass == initialTheme)
        print("PASS · preview tint, roundness, folder toggle, classic and reset leave saved settings unchanged")
        var theme = GlassTheme()
        theme.tint = .violet
        view.applyGlass(theme)
        view.rebuild()
        let search = view.searchSurface
        let native = search.effect
        precondition(!search.isHidden && search.frame.contains(view.search.frame))
        precondition(!view.search.isBezeled && search.hitTest(.zero) == nil)
        precondition(view.pageSurface.isHidden == (view.pageCount < 2))
        #if compiler(>=6.2)
        if #available(macOS 26, *), !view.reduceTransparency {
            let glass = native as! NSGlassEffectView
            precondition(glass.frame == search.bounds && glass.tintColor != nil && glass.style == .regular)
            precondition(view.panel.native && view.pageSurface.native)
        }
        #endif
        theme.style = .clear
        theme.depth = 70
        theme.roundness = 14
        theme.parts.remove(.pages)
        view.applyGlass(theme)
        view.rebuild()
        precondition(view.pageSurface.isHidden && search.effect === native)
        if let folder = view.layoutState.board.tiles.first(where: { $0.isFolder }) {
            view.openFolder(folder.id)
            precondition(search.isHidden && !view.panel.isHidden)
            if let effect = view.panel.effect { precondition(effect.frame == view.panel.bounds) }
            view.closeFolder()
        }
        let surface = GlassSurface(frame: NSRect(x: 0, y: 0, width: 150, height: 80))
        surface.configure(theme, part: .folders, opaque: true)
        precondition(surface.effect == nil && surface.layer?.backgroundColor?.alpha == 1)
        theme.style = .classic
        view.applyGlass(theme)
        view.rebuild()
        precondition(view.panel.effect == nil && search.effect == nil && view.search.isBezeled)
        view.applyGlass(initialTheme)
        view.rebuild()
        precondition(state == view.layoutState)
        print("PASS · glass, clear, classic · native=\(native != nil) · fixed surfaces · opaque fallback · layout intact")
    }

    private static func checkGridOptions(_ view: LauncherView) throws {
        let initial = view.layoutState
        let prefs = AppearanceOptions(grid: initial.board.grid)
        for size in [GridSize(columns: 4, rows: 3), GridSize(columns: 12, rows: 8), GridSize(columns: 1, rows: 1)] {
            prefs.columns.selectItem(at: size.columns - 1)
            prefs.rows.selectItem(at: size.rows - 1)
            prefs.updateGrid()
            view.setGrid(prefs.grid)
            precondition(view.layoutState.board.tiles == initial.board.tiles)
            precondition(view.columns == size.columns && view.rows == size.rows)
            for cell in view.cells { precondition(view.viewport.bounds.contains(cell.frame)) }
            for page in [0, view.pageCount / 2, view.pageCount - 1] {
                view.turn(to: page)
                let dots = view.dots.subviews.compactMap { $0 as? PageDot }.filter { !$0.isHidden }
                precondition(view.activePage == page && dots.count <= 11)
                precondition(dots.filter(\.active).map(\.tag) == [page])
                precondition(dots.allSatisfy { $0.frame.width >= 22 && view.dots.bounds.contains($0.frame) })
            }
            view.search.stringValue = "a"
            view.searchChanged()
            precondition(view.cells.count <= size.capacity)
            view.clearSearch()
            if let folder = view.layoutState.board.tiles.first(where: { $0.isFolder }) {
                view.openFolder(folder.id)
                precondition(view.cells.count <= size.capacity)
                view.closeFolder()
            }
            let data = try JSONEncoder().encode(view.layoutState)
            let saved = try JSONDecoder().decode(SavedLayout.self, from: data)
            precondition(saved.board.grid == size)
            view.undoChange()
            precondition(view.layoutState == initial)
        }
        prefs.resetGrid()
        precondition(prefs.grid == GridSize())
        let all = Set(initial.board.allIDs)
        let small = GridSize(columns: 3, rows: 2)
        view.applyLayoutOptions(grid: small, hidden: all)
        precondition(view.layoutState.board.grid == small && view.cells.isEmpty && view.index.isEmpty)
        let data = try JSONEncoder().encode(view.layoutState)
        var saved = try JSONDecoder().decode(SavedLayout.self, from: data)
        precondition(saved.hiddenIDs == all)
        saved.setHidden([], installed: all)
        precondition(saved.board.tiles == initial.board.tiles)
        view.undoChange()
        precondition(view.layoutState == initial && view.index.count == all.count)
        print("PASS · hide all, resize, reload, restore all folders and undo both tabs in one step")
        print("PASS · custom grid, settings, pages, search, folder, round trip and undo")
    }

    private static func checkPageEdges(_ view: LauncherView, export: String?) throws {
        let original = view.frame
        let safe = view.safe
        let saved = view.layoutState
        for (w, h, dock) in [(2056,1329,0), (1440,900,64), (1280,720,0), (1024,768,0)] {
            view.safe = NSEdgeInsets(top: 39, left: CGFloat(dock), bottom: 60, right: 0)
            view.setFrameSize(NSSize(width: w, height: h))
            view.layoutSubtreeIfNeeded()
            view.activePage = view.pageCount > 2 ? 1 : 0
            view.rebuild()
            view.pinnedEdit = true
            precondition(view.viewport.frame.width == view.bounds.width && view.viewport.frame.minX == 0)
            for (i, cell) in view.cells.enumerated() {
                let buttons = cell.layer?.sublayers?.filter { $0.name == "remove" && !$0.isHidden } ?? []
                precondition(buttons.count == (cell.removable ? 1 : 0))
                if let button = buttons.first {
                    precondition(button.frame.origin == cell.iconFrame.origin && button.frame.width == 21)
                    precondition(cell.iconFrame.contains(button.frame))
                }
                let expected = view.grid.minX + (CGFloat(i % view.columns) + 0.5) * view.tileSize.width
                let tile = view.convert(cell.bounds, from: cell)
                precondition(view.viewport.frame.contains(tile) && abs(tile.midX - expected) < 1)
                precondition(tile.size == view.frameForSlot(0).size)
            }
            if dock > 0, let source = view.cells.first, view.cells.count >= view.columns,
               let window = view.window {
                let last = view.cells[view.columns - 1]
                let box = last.convert(last.iconFrame, to: nil)
                let point = NSPoint(x: box.minX, y: box.midY)
                let drag = NSEvent.mouseEvent(with: .leftMouseDragged, location: point, modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: 1)!
                view.beginDrag(source, event: drag)
                precondition(view.drag.slot == view.columns - 1 && view.drag.target == nil)
                view.finishLocalDrag(nil)
            }
            for delta: CGFloat in [-51, 51] {
                view.followSwipe(delta: delta, time: 0)
                guard let slide = view.slide else { preconditionFailure("Missing slide") }
                for cell in view.cells + slide.preview {
                    let icon = view.convert(cell.iconFrame, from: cell).offsetBy(dx: view.pageOffset, dy: 0)
                    if view.bounds.contains(icon) { precondition(view.viewport.frame.contains(icon)) }
                }
                view.finishSwipe(at: 0.1, cancelled: true)
                precondition(view.deck.frame == view.viewport.bounds && view.pageOffset == 0 && view.slide == nil)
            }
            if w == 2056 {
                try snapshot(view, to: export, name: "editing")
            }
            view.pinnedEdit = false
            for cell in view.cells {
                precondition(cell.layer?.sublayers?.contains { $0.name == "remove" && !$0.isHidden } != true)
            }
        }
        view.safe = safe
        view.frame = original
        view.layoutSubtreeIfNeeded()
        view.activePage = saved.page
        view.rebuild()
        precondition(view.layoutState == saved)
        print("PASS · full-width swipe · all seven columns · side Dock · four display sizes")
    }

    private static func snapshot(_ view: NSView, to directory: String?, name: String) throws {
        guard let directory else { return }
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw CocoaError(.fileWriteUnknown)
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: url.appendingPathComponent(name + ".png"))
    }
}

extension SmokeCheck {
    /// Exercise the actual activation and dismissal code in a separate process.
    /// No system input is injected, and this process never writes the user's layout.
    static func gestureWindow(_ app: App) {
        func fail(_ message: String) -> Never {
            print("FAIL · " + message)
            exit(1)
        }
        func fingers(_ scale: Double, x: Double = 0) -> [CGPoint] {
            [(-0.2, -0.26), (-0.12, 0.15), (0.03, 0.29), (0.17, 0.13)].map {
                CGPoint(x: 0.5 + $0.0 * scale + x, y: 0.5 + $0.1 * scale)
            }
        }
        let samples = (0...16).map { Double($0) / 16 }
        let inward = samples.map { fingers(1 - $0 * 0.47) }
        let outward = Array(inward.reversed())
        let swipe = samples.map { fingers(1, x: $0 * 0.2) }
        var directions: [Pinch.Direction] = []
        let apply: (Pinch.Direction) -> Void = { motion in
            directions.append(motion)
            app.activation.perform(motion)
        }
        app.pad.apply(Catalog.scan())
        Trackpad.replay(swipe, action: apply)
        guard !app.visible, directions.isEmpty else { fail("swipe toggled launcher") }
        Trackpad.replay(inward, action: apply)
        guard app.visible, app.window.isVisible, directions == [.inward] else {
            fail("inward gesture did not open exactly once")
        }
        let started = ProcessInfo.processInfo.systemUptime
        func verify() {
            let elapsed = ProcessInfo.processInfo.systemUptime - started
            let focused = app.pad.search.currentEditor() != nil && app.window.isKeyWindow
            let visible = app.visible && app.window.isVisible && app.window.alphaValue > 0.95
            if (!visible || !focused) && elapsed < 2 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { verify() }
                return
            }
            print("Activation check · active=\(NSApp.isActive) key=\(app.window.isKeyWindow) editor=\(app.pad.search.currentEditor() != nil) visible=\(app.visible) window=\(app.window.isVisible) alpha=\(app.window.alphaValue) focused=\(focused) after=\(elapsed)s")
            guard visible && focused else { fail("visible=\(visible) focused=\(focused)") }
            func checkClose() {
                Trackpad.replay(outward, action: apply)
                guard !app.visible, directions == [.inward, .outward] else {
                    fail("outward gesture did not close exactly once")
                }
                Trackpad.replay(inward, action: apply)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.23) {
                    guard app.visible, app.window.isVisible, !app.window.ignoresMouseEvents,
                          app.pad.search.currentEditor() != nil else { fail("old fade hid the reopened grid") }
                    Trackpad.replay(outward, action: apply)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.23) {
                        guard !app.visible, !app.window.isVisible, !app.window.ignoresMouseEvents,
                              directions == [.inward, .outward, .inward, .outward] else { fail("close did not finish") }
                        print("PASS · swipe ignored · real window focused · swipe settled · reversed fade · dismissed")
                        fflush(stdout)
                        exit(0)
                    }
                }
            }
            guard app.pad.pageCount > 1 else { checkClose(); return }
            let first = app.pad.cells[0]
            app.pad.followSwipe(delta: -310, time: 0.5)
            guard let preview = app.pad.slide?.preview.first,
                  preview.superview === app.pad.deck, preview.alphaValue == 1,
                  preview.frame.offsetBy(dx: app.pad.pageOffset, dy: 0).intersects(app.pad.viewport.bounds)
            else { fail("preview clipped") }
            app.pad.finishSwipe(at: 0.55, cancelled: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                guard app.pad.activePage == 1, app.pad.slide == nil,
                      abs(app.pad.deck.frame.minX) < 0.01 else { fail("visible swipe did not settle") }
                guard app.pad.cells.first === preview else { fail("preview was recreated") }
                app.pad.followSwipe(delta: 310, time: 1.2)
                guard app.pad.slide?.preview.first === first,
                      app.pad.pageOffset > 0
                else { fail("reverse preview misplaced") }
                app.pad.finishSwipe(at: 1.25, cancelled: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                    guard app.pad.activePage == 0, app.pad.slide == nil,
                          app.pad.cells.first === first, preview.alphaValue == 0,
                          app.pad.deck.bounds == app.pad.viewport.bounds,
                          app.pad.deck.frame == app.pad.viewport.bounds else { fail("reverse did not settle") }
                    app.pad.pinnedEdit = true
                    app.pad.followSwipe(delta: -51, time: 2)
                    // Simulate losing the end phase while editing, with no more input.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
                        guard app.pad.slide == nil, app.pad.activePage == 0, app.pad.editing,
                              app.pad.deck.frame == app.pad.viewport.bounds, preview.alphaValue == 0,
                              app.pad.viewport.frame.width == app.pad.bounds.width
                        else { fail("interrupted swipe left a partial column") }
                        print("PASS · interrupted edit gesture centered without a final scroll event")
                        checkClose()
                    }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { verify() }
    }
}
