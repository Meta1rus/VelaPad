import AppKit
import PadCore

class Plane: NSView {
    override var isFlipped: Bool { true }
}

final class PageDot: NSButton {
    var active = false
    var more = false
    override func draw(_ dirtyRect: NSRect) {
        let size: CGFloat = active ? 8 : more ? 4 : 7
        NSColor.white.withAlphaComponent(active ? 1 : 0.42).setFill()
        NSBezierPath(ovalIn: NSRect(x: bounds.midX - size / 2, y: bounds.midY - size / 2,
                                    width: size, height: size)).fill()
    }
}

final class LauncherView: Plane, NSSearchFieldDelegate {
    var layoutState = SavedLayout()
    var apps: [String: Application] = [:]
    var index: [IndexEntry] = []
    let cache = IconCache()
    var storeURL: URL? = SavedLayout.location
    var folderID: String?
    var folderPage = 0
    var resultPage = 0
    var activePage: Int {
        get { searching ? resultPage : folderID != nil ? folderPage : layoutState.page }
        set {
            if searching { resultPage = newValue }
            else if folderID != nil { folderPage = newValue }
            else { layoutState.page = newValue }
        }
    }
    var pageCount = 1
    var selected: Int? { didSet { if selected != oldValue { updateSelection() } } }
    var cells: [TileView] = []
    private var reusable: [String: TileView] = [:]
    private let tileLimit = 164
    private let trimLimit = Board.capacity * 4
    private var preload: DispatchWorkItem?
    private var lastQuery = ""
    var pinnedEdit = false { didSet { updateEditing() } }
    var optionDown = false { didSet { updateEditing() } }
    var editing: Bool { pinnedEdit || optionDown }
    var slide: PageSlide?
    let viewport = Plane()
    let pageTrack = Plane()
    let deck = Plane()
    var glass = GlassTheme.saved
    var reduceTransparency = false
    let panel = GlassSurface()
    let searchSurface = GlassSurface()
    let pageSurface = GlassSurface()
    let search = NSSearchField()
    let titleField = NSTextField()
    let shade = Backdrop()
    let dots = Plane()
    private let message = NSTextField(labelWithString: "")
    var grid = NSRect.zero
    // The grid determines slot positions. Only the screen (or an open folder)
    // should cut off a moving page, never the outer columns of the grid.
    var gridInsetX: CGFloat { grid.minX - viewport.frame.minX }
    var columns = Board.columns
    var rows = Board.rows
    var tileSize = NSSize.zero
    var safe = NSEdgeInsets(top: 28, left: 0, bottom: 60, right: 0)
    var searching: Bool { !search.stringValue.isEmpty }
    var close: () -> Void = {}
    var refresh: () -> Void = {}
    var showSettings: () -> Void = {}
    var pending: [String: Application] = [:]
    var badges: [String: String] = [:] {
        didSet {
            guard badges != oldValue else { return }
            let changed = Set(badges.keys).union(oldValue.keys).filter { badges[$0] != oldValue[$0] }
            for cell in reusable.values where cell.tile.appIDs.contains(where: changed.contains) {
                cell.invalidateArtwork()
            }
        }
    }
    var transfers: [String: Progress] = [:]
    var drag = DragState()
    var scroll = ScrollState()
    private var undoLayouts: [SavedLayout] = []
    private var saved: SavedLayout?
    private var lastSize = NSSize.zero
    var inDialog = false

    override var acceptsFirstResponder: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        appearance = NSAppearance(named: .vibrantDark)
        for view in [shade, panel, viewport, searchSurface, search, titleField, pageSurface, dots, message] {
            addSubview(view)
        }
        viewport.wantsLayer = true
        viewport.layer?.masksToBounds = true
        viewport.addSubview(pageTrack)
        pageTrack.wantsLayer = true
        pageTrack.layer?.masksToBounds = false
        pageTrack.addSubview(deck)
        deck.wantsLayer = true
        search.placeholderString = tr("Search", "Поиск")
        search.focusRingType = .none
        search.font = .systemFont(ofSize: 14)
        search.controlSize = .large
        search.alignment = .center
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.target = self
        search.action = #selector(searchChanged)
        search.setAccessibilityLabel(tr("Search apps", "Поиск приложений"))
        applyGlass(glass)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(systemAppearanceChanged(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        titleField.isBezeled = false
        titleField.drawsBackground = false
        titleField.alignment = .center
        titleField.textColor = .white
        titleField.focusRingType = .none
        titleField.font = .systemFont(ofSize: 26, weight: .medium)
        titleField.delegate = self
        titleField.setAccessibilityLabel(tr("Folder name", "Имя папки"))
        message.textColor = .white
        message.font = .systemFont(ofSize: 21, weight: .medium)
        message.alignment = .center
        registerForDraggedTypes([.fileURL])
        allowedTouchTypes = [.indirect]
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        if bounds.size != lastSize {
            lastSize = bounds.size
            rebuild()
        }
    }

    func apply(_ list: [Application]) {
        guard !list.isEmpty else { return }
        invalidateTiles()
        let previous = Set(apps.keys)
        apps = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        if previous != Set(apps.keys) { undoLayouts.removeAll() }
        rebuildIndex()
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        layoutState.markInstalls(list, running: running)
        let hidden = layoutState.hiddenIDs
        Catalog.update(&layoutState.board, using: list.filter { !hidden.contains($0.id) })
        if let folderID, layoutState.board.tile(folderID)?.isFolder != true { self.folderID = nil }
        layoutState.page = max(0, min(layoutState.page, layoutState.board.pages.count - 1))
        let pages = layoutState.board.pages
        let nearby = pages.indices.sorted { abs($0 - layoutState.page) < abs($1 - layoutState.page) }
        let closest = nearby.prefix(3).flatMap { pages[$0] }
        let members = closest.flatMap(\.children)
        let visible = closest.flatMap { $0.appIDs.prefix(9) }
        let icons = visible + closest.flatMap { $0.children.dropFirst(9) }
        cache.warm(icons.prefix(tileLimit).compactMap { apps[$0] })
        rebuild()
        let neighbors = nearby.prefix(3).flatMap { page in
            pages[page].enumerated().map { ($0.offset, $0.element) }
        }
        let capacity = layoutState.board.grid.capacity
        let inFolders = members.prefix(tileLimit).enumerated().map { ($0.offset % capacity, Tile($0.element)) }
        preloadNext((neighbors + inFolders)[...], delay: 0.18)
        persist()
    }

    // Prime the active page and its neighbors, then folder members used by search. Work
    // one tile at a time and yield to any interaction with the grid.
    private func preloadNext(_ queue: ArraySlice<(Int, Tile)>, delay: Double = 0.007) {
        guard let (index, item) = queue.first else { preload = nil; return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.preload = nil
            guard self.slide == nil, !self.searching, self.folderID == nil,
                  self.drag.source == nil, !self.inDialog, !self.editing,
                  self.reusable.count < self.tileLimit else { return }
            let current = item.isFolder ? self.layoutState.board.tile(item.id) == item : self.apps[item.id] != nil
            if let cell = self.reusable[item.id], cell.tile == item {
                // A background launch can prepare the first page before the
                // first pinch. An already visible page simply reuses its image.
                cell.prepareArtwork()
            } else if current && self.reusable[item.id] == nil {
                let cell = TileView(tile: item, owner: self, frame: self.frameForSlot(index))
                cell.alphaValue = 0
                cell.setAccessibilityElement(false)
                self.deck.addSubview(cell)
                self.reusable[item.id] = cell
                cell.prepareArtwork()
            }
            self.preloadNext(queue.dropFirst())
        }
        preload = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func markOpened(_ id: String) {
        guard layoutState.markOpened(id) else { return }
        for cell in reusable.values where cell.tile.appIDs.contains(id) { cell.invalidateArtwork() }
        persist()
    }

    func refreshIcons() {
        cache.clear()
        for cell in reusable.values { cell.invalidateArtwork() }
        refresh()
    }

    func refreshGlassTiles() {
        for cell in reusable.values where cell.tile.isFolder || cell.selected || cell.dropTarget {
            cell.updateGlass()
        }
    }

    func persist() {
        guard drag.source == nil, let storeURL, saved != layoutState else { return }
        do {
            try layoutState.write(at: storeURL)
            saved = layoutState
        } catch { alert(error.localizedDescription) }
    }

    func label(for app: Application) -> String { layoutState.labels?[app.id] ?? app.name }

    private func rebuildIndex() {
        let hidden = layoutState.hiddenIDs
        let ordered = apps.values.filter { !hidden.contains($0.id) }.sorted {
            let order = label(for: $0).localizedStandardCompare(label(for: $1))
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        index = ordered.map { $0.entry(label: layoutState.labels?[$0.id]) }
    }

    private func remember(_ before: SavedLayout) {
        undoLayouts.append(before)
        if undoLayouts.count > 30 { undoLayouts.removeFirst() }
    }

    func setLabel(_ id: String, to title: String) {
        guard let app = apps[id] else { return }
        let before = layoutState
        layoutState.rename(app, to: title)
        guard before.labels != layoutState.labels else { return }
        remember(before)
        reusable.removeValue(forKey: id)?.removeFromSuperview()
        rebuildIndex()
        persist()
        rebuild()
    }

    func change(_ edit: (inout Board) -> Void) {
        let before = layoutState
        edit(&layoutState.board)
        if before.board != layoutState.board { remember(before) }
        layoutState.page = min(layoutState.page, max(0, layoutState.board.pages.count - 1))
        persist()
    }

    func setGrid(_ size: GridSize) {
        applyLayoutOptions(grid: size, hidden: layoutState.hiddenIDs)
    }

    func setHidden(_ desired: Set<String>) {
        applyLayoutOptions(grid: layoutState.board.grid, hidden: desired)
    }

    // Saving both tabs is a single edit. Restore hidden positions against
    // the old grid before compacting it, then persist exactly once.
    func applyLayoutOptions(grid: GridSize, hidden: Set<String>) {
        guard drag.source == nil else { return }
        let before = layoutState
        if hidden != before.hiddenIDs { layoutState.setHidden(hidden, installed: Set(apps.keys)) }
        if grid != before.board.grid {
            let page = layoutState.page
            layoutState.page = layoutState.board.resize(grid, currentPage: page)
        }
        guard layoutState != before else { return }
        remember(before)
        if before.hidden != layoutState.hidden {
            rebuildIndex()
            invalidateTiles()
        } else { preload?.cancel() }
        prepare()
        persist()
    }

    func undoChange() {
        guard let restored = undoLayouts.popLast() else { return }
        layoutState.board = restored.board
        layoutState.page = restored.page
        if layoutState.labels != restored.labels || layoutState.hidden != restored.hidden {
            layoutState.labels = restored.labels
            layoutState.hidden = restored.hidden
            invalidateTiles()
            rebuildIndex()
        }
        folderID = nil
        pinnedEdit = false
        clearSearch()
        rebuild()
        persist()
    }

    func replaceGrid(_ board: Board, page: Int, backup: Bool) throws {
        let expected = Set(apps.keys).subtracting(layoutState.hiddenIDs)
        guard let storeURL, drag.source == nil, !apps.isEmpty,
              board.allIDs.count == expected.count, Set(board.allIDs) == expected else {
            throw CocoaError(.fileWriteUnknown)
        }
        var replacement = layoutState
        replacement.board = board
        replacement.page = min(max(0, page), max(0, board.pages.count - 1))
        if replacement == layoutState { return }
        if backup {
            let directory = SavedLayout.backups(for: storeURL)
            let name = "Launchpad-\(Int64(Date().timeIntervalSince1970 * 1000))-\(UUID()).json"
            try layoutState.write(at: directory.appending(path: name))
        }
        // Keep the previous grid in memory until the replacement is safely on disk.
        try replacement.write(at: storeURL)
        remember(layoutState)
        layoutState = replacement
        saved = replacement
        prepare()
    }

    func prepare() {
        resetSlide()
        scroll = ScrollState()
        folderID = nil
        selected = nil
        pinnedEdit = false
        optionDown = NSEvent.modifierFlags.contains(.option)
        if drag.proxy != nil { finishLocalDrag(nil) }
        drag = DragState()
        clearSearch()
        rebuild()
    }

    func clearSearch() {
        lastQuery = ""
        if searching { search.stringValue = "" }
        resultPage = 0
        selected = nil
    }

    @objc func searchChanged() {
        guard lastQuery != search.stringValue || folderID != nil else { return }
        lastQuery = search.stringValue
        folderID = nil
        resultPage = 0
        selected = searching ? 0 : nil
        rebuild()
    }

    func controlTextDidChange(_ notification: Notification) {
        if notification.object as? NSSearchField === search { searchChanged() }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        if notification.object as? NSTextField === titleField { finishRename() }
    }

    func finishRename() {
        guard let id = folderID, titleField.stringValue != layoutState.board.tile(id)?.title else { return }
        change { $0.rename(id, to: titleField.stringValue) }
        titleField.stringValue = layoutState.board.tile(id)?.title ?? ""
    }

    func openFolder(_ id: String, rename: Bool = false) {
        guard let tile = layoutState.board.tile(id), tile.isFolder else { return }
        let icon = cells.first(where: { $0.tile.id == id }).map { convert($0.iconFrame, from: $0) }
        clearSearch()
        folderID = id
        folderPage = 0
        titleField.stringValue = tile.title ?? ""
        rebuild(zoom: icon == nil)
        if let icon, window?.isVisible == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            expandFolder(from: icon)
        }
        window?.makeFirstResponder(rename ? titleField : self)
        if rename { titleField.selectText(nil) }
    }

    private func expandFolder(from icon: NSRect) {
        let start = CGPoint(x: icon.midX, y: icon.midY)
        let scale = min(0.35, max(0.1, icon.width / panel.frame.width))
        for view in [panel, viewport, titleField, pageSurface, dots] {
            guard let layer = view.layer else { continue }
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = scale
            grow.toValue = 1
            let move = CABasicAnimation(keyPath: "position")
            move.fromValue = CGPoint(x: start.x + (layer.position.x - start.x) * scale,
                                     y: start.y + (layer.position.y - start.y) * scale)
            move.toValue = layer.position
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.35
            fade.toValue = 1
            let group = CAAnimationGroup()
            group.animations = [grow, move, fade]
            group.preferredFrameRateRange = motionRate
            group.duration = 0.21
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(group, forKey: "folderOpen")
        }
    }

    func closeFolder() {
        guard folderID != nil else { return }
        finishRename()
        folderID = nil
        selected = nil
        rebuild(zoom: true)
        window?.makeFirstResponder(search)
    }

    func pageItems() -> [Tile] {
        var board = layoutState.board
        if !pending.isEmpty {
            board.reconcile(board.allIDs + pending.keys.sorted())
        }
        let capacity = columns * rows
        let flat: [Tile]
        if searching {
            flat = IndexEntry.matches(search.stringValue, in: index + pending.values.map(\.indexEntry)).map(Tile.init)
        } else if let folderID {
            flat = (board.tile(folderID)?.children ?? []).map(Tile.init)
        } else {
            pageCount = max(1, board.pages.count)
            if let source = drag.source, let pos = board.position(source),
               pos.page < board.pages.count - 1 || board.pages[pos.page].count > 1 ||
               board.pages[pos.page][pos.index].children.count > 1 {
                pageCount += 1
            }
            activePage = min(max(0, activePage), pageCount - 1)
            return board.pages.indices.contains(activePage) ? board.pages[activePage] : []
        }
        pageCount = max(1, (flat.count + capacity - 1) / capacity)
        if folderID != nil, let source = drag.source, flat.count.isMultiple(of: capacity),
           !flat.contains(where: { $0.id == source }) { pageCount += 1 }
        activePage = min(max(0, activePage), pageCount - 1)
        return Array(flat.dropFirst(activePage * capacity).prefix(capacity))
    }

    private func positionControls() {
        shade.frame = bounds
        let available = NSRect(x: safe.left, y: safe.top, width: max(360, bounds.width - safe.left - safe.right),
                               height: max(270, bounds.height - safe.top - safe.bottom))
        let folder = folderID != nil
        panel.isHidden = !folder
        titleField.isHidden = !folder
        search.isHidden = folder
        search.frame = NSRect(x: available.midX - 122, y: available.minY + 13, width: 244, height: 32).integral
        searchSurface.isHidden = folder || !glass.uses(.search)
        searchSurface.frame = search.frame.insetBy(dx: -10, dy: -3)
        let size = layoutState.board.grid
        columns = size.columns
        rows = size.rows
        if let folderID, let members = layoutState.board.tile(folderID)?.children {
            // Reserve room for an incoming drag, but avoid a large empty panel
            // for small folders. Full folder pages use the same grid as the desktop.
            let incoming = drag.source.map { members.contains($0) ? 0 : 1 } ?? 0
            rows = min(size.rows, max(2, (members.count + incoming + columns - 1) / columns))
        }
        let maxHeight = available.height - (folder ? 142 : 112)
        let pageHeight = max(120, min(maxHeight, folder ? available.height * 0.84 : 950, 950))
        let height = pageHeight * CGFloat(rows) / CGFloat(size.rows)
        let width = min(available.width * (folder ? 0.82 : 0.89),
                        height / CGFloat(rows) * CGFloat(columns) * 1.36)
        grid = NSRect(x: available.midX - width / 2,
                      y: available.midY - height / 2 + (folder ? 15 : 8),
                      width: width, height: height).integral
        tileSize = NSSize(width: grid.width / CGFloat(columns), height: grid.height / CGFloat(rows))
        viewport.frame = folder ? grid.insetBy(dx: -10, dy: 0) :
            NSRect(x: bounds.minX, y: grid.minY, width: bounds.width, height: grid.height)
        pageTrack.frame = viewport.bounds
        deck.frame = pageTrack.bounds
        panel.frame = NSRect(x: grid.minX - 25, y: grid.minY - 67, width: grid.width + 50, height: grid.height + 118)
        titleField.frame = NSRect(x: grid.midX - grid.width * 0.39, y: grid.minY - 50,
                                  width: grid.width * 0.78, height: 36)
        message.frame = NSRect(x: available.minX, y: available.midY - 16, width: available.width, height: 32)
    }

    func frameForSlot(_ i: Int) -> NSRect {
        let box = NSRect(x: gridInsetX + CGFloat(i % columns) * tileSize.width,
                         y: CGFloat(i / columns) * tileSize.height,
                         width: tileSize.width, height: tileSize.height)
        // Round the origin independently. Integralizing the enclosing rect made
        // some columns one point wider and forced redraws on search or reorder.
        let width = floor(min(box.width - 6, 230))
        let height = floor(min(box.height - 4, 161, width * 0.89 + 27))
        return NSRect(x: (box.midX - width / 2).rounded(), y: (box.midY - height / 2).rounded(),
                      width: width, height: height)
    }

    func invalidateTiles() {
        preload?.cancel()
        preload = nil
        resetSlide()
        for cell in reusable.values { cell.removeFromSuperview() }
        reusable.removeAll(keepingCapacity: true)
    }

    // Keep layer contents attached between visits. Rebuilding the entire view
    // hierarchy makes AppKit render every icon and text shadow on each keystroke.
    func tiles(_ items: [Tile], previewOffset: NSPoint = .zero) -> [TileView] {
        let preview = previewOffset != .zero
        return items.enumerated().map { i, item in
            let frame = frameForSlot(i).offsetBy(dx: previewOffset.x, dy: previewOffset.y)
            let cell: TileView
            if let cached = reusable[item.id], cached.tile == item {
                cell = cached
                if frame.size != cell.frame.size { cell.needsDisplay = true }
                if frame != cell.frame { cell.frame = frame }
            } else {
                reusable[item.id]?.removeFromSuperview()
                cell = TileView(tile: item, owner: self, frame: frame)
                reusable[item.id] = cell
            }
            if cell.superview !== deck { deck.addSubview(cell) }
            let accessible = !preview
            if cell.isAccessibilityElement() != accessible { cell.setAccessibilityElement(accessible) }
            cell.selected = !preview && selected == i
            cell.editing = editing
            if cell.progress !== transfers[item.id] { cell.progress = transfers[item.id] }
            let alpha: CGFloat = item.id == drag.source ? 0.22 : 1
            if cell.alphaValue != alpha { cell.alphaValue = alpha }
            return cell
        }
    }

    func rebuild(transition: Int = 0, zoom: Bool = false, axis: PageAxis = .horizontal) {
        guard bounds.width > 0 else { return }
        for view in [panel, viewport, titleField, pageSurface, dots] { view.layer?.removeAnimation(forKey: "folderOpen") }
        resetSlide()
        positionControls()
        viewport.layer?.mask = nil
        let items = pageItems()
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && (transition != 0 || zoom) {
            let animation: CAAnimation
            if transition == 0 {
                let reveal = CABasicAnimation(keyPath: "opacity")
                reveal.fromValue = 0.55
                reveal.toValue = 1
                animation = reveal
            } else {
                let push = CATransition()
                if axis == .vertical { fadeScrollingRows(discrete: true) }
                push.type = .push
                if axis == .vertical { push.subtype = transition < 0 ? .fromTop : .fromBottom }
                else { push.subtype = transition < 0 ? .fromLeft : .fromRight }
                animation = push
            }
            animation.duration = 0.17
            animation.preferredFrameRateRange = motionRate
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            deck.layer?.add(animation, forKey: "page")
        }
        let visible = Set(items.map(\.id))
        for cell in cells where !visible.contains(cell.tile.id) {
            cell.alphaValue = 0
            cell.editing = false
            cell.dropTarget = false
            cell.setAccessibilityElement(false)
        }
        cells = tiles(items)
        if reusable.count > tileLimit {
            let unused = reusable.keys.filter { !visible.contains($0) }.prefix(reusable.count - trimLimit)
            for id in unused { reusable.removeValue(forKey: id)?.removeFromSuperview() }
        }
        if let selected, !cells.indices.contains(selected) { self.selected = cells.isEmpty ? nil : 0 }
        updateSelection()
        message.isHidden = !items.isEmpty || drag.source != nil
        if !message.isHidden {
            if searching { message.stringValue = tr("No results", "Ничего не найдено") }
            else if !apps.isEmpty && index.isEmpty {
                message.stringValue = tr("All apps are hidden. Open Settings (⌘,).", "Все приложения скрыты. Откройте настройки (⌘,).")
            } else { message.stringValue = tr("Looking for apps…", "Поиск приложений…") }
        }
        updatePageDots()
    }

    // A one-icon page can produce hundreds of pages. Keep the buttons usable
    // and slide the range of page numbers under a fixed row of indicators.
    private func updatePageDots() {
        let step: CGFloat = 22
        let width = folderID == nil ? bounds.width : panel.frame.width - 16
        let count = min(pageCount, max(3, min(11, Int(width / step))))
        let start = min(max(0, activePage - count / 2), pageCount - count)
        for dot in dots.subviews.dropFirst(count) where !dot.isHidden { dot.isHidden = true }
        let y = folderID == nil ? min(grid.maxY + 8, bounds.height - safe.bottom - 27) : grid.maxY + 7
        dots.frame = NSRect(x: grid.midX - step * CGFloat(count) / 2, y: y,
                            width: step * CGFloat(count), height: 30)
        pageSurface.isHidden = !glass.uses(.pages) || count < 2
        pageSurface.frame = dots.frame.insetBy(dx: -8, dy: 0)
        for i in 0..<count {
            let page = start + i
            let frame = NSRect(x: CGFloat(i) * step, y: 0, width: step, height: 30)
            let dot: PageDot
            if dots.subviews.indices.contains(i), let existing = dots.subviews[i] as? PageDot {
                dot = existing
                if dot.isHidden { dot.isHidden = false }
            } else {
                dot = PageDot(frame: frame)
                dot.tag = -1
                dot.target = self
                dot.action = #selector(clickedPage(_:))
                dot.title = ""
                dot.isBordered = false
                dots.addSubview(dot)
            }
            let more = (i == 0 && start > 0) || (i == count - 1 && page < pageCount - 1)
            guard dot.tag != page || dot.active != (activePage == page) || dot.more != more else { continue }
            dot.tag = page
            dot.active = activePage == page
            dot.more = more
            let title = tr("Page ", "Страница ") + String(page + 1)
            dot.setAccessibilityLabel(title)
            dot.toolTip = title
            dot.setAccessibilityValue(dot.active ? 1 : 0)
            dot.needsDisplay = true
        }
    }

    @objc private func clickedPage(_ sender: PageDot) { turn(to: sender.tag) }

    func turn(to page: Int, axis: PageAxis = .horizontal) {
        guard (0..<pageCount).contains(page), page != activePage else { return }
        let direction = page - activePage
        activePage = page
        selected = searching ? 0 : nil
        rebuild(transition: direction, axis: axis)
        if drag.source == nil { persist() }
    }

    private func updateSelection() {
        for (i, cell) in cells.enumerated() { cell.selected = selected == i }
    }

    private func updateEditing() {
        for cell in cells where cell.editing != editing { cell.editing = editing }
        for cell in slide?.preview ?? [] where cell.editing != editing { cell.editing = editing }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event) }
        else if pinnedEdit { pinnedEdit = false }
        else if folderID != nil {
            if !panel.frame.contains(point) { closeFolder() }
            else { window?.makeFirstResponder(self) }
        } else { close() }
    }

    override func rightMouseDown(with event: NSEvent) { menu(for: nil, event: event) }
}
