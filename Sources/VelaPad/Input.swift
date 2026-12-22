import AppKit
import PadCore

struct ScrollState {
    var distance: CGFloat = 0
    var last: TimeInterval = 0
    var turned = false
}

final class PadWindow: NSPanel {
    weak var pad: LauncherView?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if ignoresMouseEvents && (event.type == .keyDown || event.type == .scrollWheel) { return }
        guard let pad, !pad.inDialog else { super.sendEvent(event); return }
        if pad.drag.proxy != nil {
            switch event.type {
            case .leftMouseDragged: pad.trackLocalDrag(event); return
            case .leftMouseUp: pad.finishLocalDrag(event); return
            case .keyDown:
                if event.keyCode == 53 { pad.finishLocalDrag(nil) }
                return
            default: break
            }
        }
        if event.type == .keyDown || event.type == .leftMouseDown || event.type == .rightMouseDown {
            pad.centerForInput()
        }
        switch event.type {
        case .flagsChanged:
            pad.optionDown = event.modifierFlags.contains(.option)
        case .keyDown:
            if pad.handleKey(event) { return }
        case .scrollWheel:
            pad.scrollWheel(with: event)
            return
        case .swipe:
            pad.swipe(with: event)
            return
        default: break
        }
        super.sendEvent(event)
    }
}

extension LauncherView {
    override func scrollWheel(with event: NSEvent) {
        guard drag.source == nil else { return }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) || !event.momentumPhase.isEmpty {
            finishSwipe(at: event.timestamp, cancelled: event.phase.contains(.cancelled))
            return
        }
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        let now = event.timestamp
        if event.phase.contains(.began) || now - scroll.last > 0.26 {
            centerForInput()
            scroll.turned = false
            scroll.distance = 0
        }
        scroll.last = now
        guard !scroll.turned else { return }
        if event.hasPreciseScrollingDeltas, !event.phase.isEmpty,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
           slide != nil || abs(dx) > abs(dy) {
            followSwipe(delta: dx, time: now)
            return
        }
        let delta = abs(dx) > abs(dy) ? dx : dy
        if delta * scroll.distance < 0 { scroll.distance = 0 }
        scroll.distance += delta
        if abs(scroll.distance) >= (event.hasPreciseScrollingDeltas ? 30 : 0.5) {
            scroll.turned = true
            turn(to: activePage + (scroll.distance < 0 ? 1 : -1))
        }
    }

    override func swipe(with event: NSEvent) {
        if slide == nil && event.deltaX != 0 { turn(to: activePage + (event.deltaX < 0 ? 1 : -1)) }
    }

    func handleKey(_ event: NSEvent) -> Bool {
        let key = event.keyCode
        let flags = event.modifierFlags
        let cmd = flags.contains(.command)
        let text = event.charactersIgnoringModifiers?.lowercased()
        if cmd && (key == 13 || key == 4) { close(); return true }
        if cmd && key == 43 { showSettings(); return true }
        if cmd && key == 15 { cache.clear(); refresh(); return true }
        if titleField.currentEditor() != nil {
            if key == 53 {
                titleField.stringValue = folderID.flatMap { layoutState.board.tile($0)?.title } ?? ""
                window?.makeFirstResponder(self)
                return true
            }
            if key == 36 || key == 76 {
                finishRename()
                window?.makeFirstResponder(self)
                return true
            }
            return false
        }
        if (search.currentEditor() as? NSTextView)?.hasMarkedText() == true { return false }
        if cmd && key == 6 && !searching { undoChange(); return true }
        if cmd && key == 3 {
            closeFolder()
            window?.makeFirstResponder(search)
            search.selectText(nil)
            return true
        }
        if cmd && key == 9 && folderID != nil { closeFolder() }
        switch key {
        case 120:
            if let i = selected, cells.indices.contains(i) { rename(cells[i].tile) }
            else if folderID != nil { titleField.selectText(nil) }
        case 53:
            if pinnedEdit { pinnedEdit = false }
            else if searching { clearSearch(); rebuild() }
            else if folderID != nil { closeFolder() }
            else { close() }
        case 36, 76:
            if let i = selected, cells.indices.contains(i) {
                let item = cells[i].tile
                if cmd && !item.isFolder { reveal(item.id) }
                else { activate(item) }
            } else if folderID != nil { titleField.selectText(nil) }
            else if let item = cells.first?.tile { activate(item) }
        case 123, 124, 125, 126, 48:
            if cmd && (key == 123 || key == 124) {
                turn(to: activePage + (key == 123 ? -1 : 1))
            } else {
                let delta = key == 125 ? columns : key == 126 ? -columns :
                    key == 123 || (key == 48 && flags.contains(.shift)) ? -1 : 1
                moveSelection(delta)
            }
        case 116, 121: turn(to: activePage + (key == 116 ? -1 : 1))
        case 115: turn(to: 0)
        case 119: turn(to: pageCount - 1)
        case 51, 117:
            if (editing || cmd), let i = selected, cells.indices.contains(i), cells[i].removable {
                confirmTrash(cells[i].tile.id)
            } else { return false }
        default:
            if cmd || flags.contains(.control) { return false }
            guard let text, !text.isEmpty, !text.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0) || (0xF700...0xF8FF).contains($0.value)
            }) else { return false }
            if folderID != nil { closeFolder() }
            if search.currentEditor() == nil { window?.makeFirstResponder(search) }
            return false
        }
        return true
    }

    func moveSelection(_ delta: Int) {
        guard !cells.isEmpty else { return }
        guard let current = selected else { selected = delta > 0 ? 0 : cells.count - 1; return }
        let next = current + delta
        if cells.indices.contains(next) { selected = next }
        else if next < 0 && activePage > 0 {
            turn(to: activePage - 1)
            selected = max(0, cells.count + next)
        } else if next >= cells.count && activePage + 1 < pageCount {
            let count = cells.count
            turn(to: activePage + 1)
            selected = min(next - count, max(0, cells.count - 1))
        }
    }
}
