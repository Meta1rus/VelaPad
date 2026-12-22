import AppKit
import PadCore

struct DragState {
    var source: String?
    var edge = 0
    var edgeTimer: Timer?
    var slot = 0
    var target: String?
    var outsideFolder = false
    var marker: NSView?
    var initialPage = 0
    var accepted = false
    var proxy: NSImageView?
    var pickup = NSPoint.zero
}

extension LauncherView: NSDraggingSource {
    func beginDrag(_ cell: TileView, event: NSEvent) {
        guard transfers[cell.tile.id] == nil else { return }
        let frame = convert(cell.iconFrame, from: cell)
        let image: NSImage
        if cell.tile.isFolder, let bitmap = cell.bitmapImageRepForCachingDisplay(in: cell.iconFrame) {
            cell.cacheDisplay(in: cell.iconFrame, to: bitmap)
            image = NSImage(size: frame.size)
            image.addRepresentation(bitmap)
        } else if let icon = cell.icons.first {
            image = icon
        } else { return }
        let proxy = NSImageView(frame: frame)
        proxy.image = image
        proxy.imageScaling = .scaleProportionallyUpOrDown
        proxy.alphaValue = 0.92
        addSubview(proxy)
        drag = DragState(source: cell.tile.id, initialPage: layoutState.page, proxy: proxy)
        drag.pickup = NSPoint(x: frame.width / 2, y: frame.height / 2)
        cell.alphaValue = 0.22
        if !searching && folderID == nil { rebuild() }
        trackLocalDrag(event)
    }

    // Keep a drag inside the grid independent of the source view. It can disappear
    // when an edge changes the page or a folder collapses during the same drag.
    func trackLocalDrag(_ event: NSEvent) {
        guard let id = drag.source, let proxy = drag.proxy else { return }
        let point = convert(event.locationInWindow, from: nil)
        proxy.setFrameOrigin(NSPoint(x: point.x - drag.pickup.x, y: point.y - drag.pickup.y))
        // Hand real application URLs to the system when crossing toward the Dock.
        let dock = point.y >= bounds.maxY - max(4, safe.bottom) ||
            (safe.left > 4 && point.x <= safe.left) ||
            (safe.right > 4 && point.x >= bounds.maxX - safe.right)
        if let app = apps[id], (dock || searching), event.type == .leftMouseDragged {
            endTracking()
            let item = NSDraggingItem(pasteboardWriter: app.url as NSURL)
            item.setDraggingFrame(proxy.frame, contents: proxy.image)
            proxy.removeFromSuperview()
            drag.proxy = nil
            _ = beginDraggingSession(with: [item], event: event, source: self)
            return
        }
        updateDrop(at: point, id: id)
    }

    func finishLocalDrag(_ event: NSEvent?) {
        guard let id = drag.source, let proxy = drag.proxy else { return }
        proxy.removeFromSuperview()
        if let event, !searching, bounds.contains(convert(event.locationInWindow, from: nil)) {
            trackLocalDrag(event)
            endTracking()
            commitDrop(id)
        } else {
            endTracking()
            layoutState.page = drag.initialPage
        }
        drag = DragState()
        rebuild()
        persist()
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation {
        if context == .withinApplication { return .move }
        if let source = drag.source, apps[source] != nil { return [.copy, .link, .generic] }
        return []
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                         operation: NSDragOperation) {
        endTracking()
        if !drag.accepted { layoutState.page = drag.initialPage }
        drag = DragState()
        rebuild()
        persist()
    }

    private func endTracking() {
        drag.edgeTimer?.invalidate()
        drag.edgeTimer = nil
        drag.edge = 0
        drag.marker?.removeFromSuperview()
        drag.marker = nil
        for cell in cells { cell.dropTarget = false }
    }

    private func scheduleEdge(_ direction: Int) {
        guard direction != drag.edge else { return }
        drag.edgeTimer?.invalidate()
        drag.edge = direction
        guard direction != 0 else { return }
        let timer = Timer(timeInterval: 0.58, repeats: true) { [weak self] _ in
            guard let self, self.drag.source != nil else { return }
            if self.drag.edge == 2 {
                self.endTracking()
                self.closeFolder()
                return
            }
            self.drag.target = nil
            self.drag.marker?.removeFromSuperview()
            self.turn(to: self.activePage + self.drag.edge)
        }
        drag.edgeTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let id = drag.source, sender.draggingSource as? LauncherView === self else {
            return sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]) ? .copy : []
        }
        guard !searching else { return [] }
        updateDrop(at: convert(sender.draggingLocation, from: nil), id: id)
        return .move
    }

    private func updateDrop(at point: NSPoint, id: String) {
        let local = deck.convert(point, from: self)
        drag.outsideFolder = folderID != nil && !panel.frame.contains(point)
        if drag.outsideFolder {
            scheduleEdge(2)
        } else {
            let limits = folderID == nil ? bounds : panel.frame
            scheduleEdge(point.x < limits.minX + 34 ? -1 : point.x > limits.maxX - 34 ? 1 : 0)
        }

        drag.target = nil
        drag.marker?.removeFromSuperview()
        for cell in cells { cell.dropTarget = false }
        if drag.outsideFolder { return }
        let row = max(0, min(rows - 1, Int(local.y / tileSize.height)))
        let col = max(0, min(columns - 1, Int(local.x / tileSize.width)))
        let i = row * columns + col
        if folderID == nil, apps[id] != nil, i < cells.count, cells[i].tile.id != id,
           !cells[i].tile.children.contains(id), pending[cells[i].tile.id] == nil {
            let cell = cells[i]
            let icon = cell.convert(cell.iconFrame, to: deck)
            if icon.insetBy(dx: icon.width * 0.2, dy: icon.height * 0.18).contains(local) {
                cell.dropTarget = true
                drag.target = cell.tile.id
                return
            }
        }
        let after = local.x > (CGFloat(col) + 0.5) * tileSize.width
        let slot = min(cells.count, i + (after ? 1 : 0))
        drag.slot = slot
        let trailing = slot > 0 && (slot == cells.count || (slot % columns == 0 && after))
        let reference = frameForSlot(trailing ? slot - 1 : slot)
        let marker = NSView(frame: NSRect(x: (trailing ? reference.maxX : reference.minX) - 1.5,
                                          y: reference.minY + 10, width: 3, height: reference.height - 20))
        marker.round(1.5, fill: .white.withAlphaComponent(0.94))
        drag.marker = marker
        deck.addSubview(marker)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { endTracking() }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let id = drag.source, sender.draggingSource as? LauncherView === self else {
            let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            let valid = urls.filter { Catalog.read($0) != nil }
            addApps(valid)
            return !valid.isEmpty
        }
        guard !searching else { return false }
        _ = draggingUpdated(sender)
        endTracking()
        drag.accepted = true
        commitDrop(id)
        return true
    }

    func commitDrop(_ id: String) {
        let page = activePage
        let slot = drag.slot
        if let folderID, drag.outsideFolder, let loc = layoutState.board.position(folderID) {
            closeFolder()
            change { $0.move(id, page: loc.page, slot: loc.index + 1) }
        } else if let folderID {
            let position = page * columns * rows + slot
            change { $0.reorder(id, inFolder: folderID, slot: position) }
        } else if let target = drag.target {
            let wasFolder = layoutState.board.tile(target)?.isFolder == true
            var created: String?
            let name = tr("Folder", "Папка")
            change { created = $0.group(id, onto: target, title: name) }
            if let created, !wasFolder { openFolder(created, rename: true) }
        } else {
            change { $0.move(id, page: page, slot: slot) }
        }
        if let loc = layoutState.board.position(id) { layoutState.page = loc.page }
        selected = nil
        rebuild()
    }
}
