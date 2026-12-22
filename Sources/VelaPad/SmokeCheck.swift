import AppKit
import PadCore

// Run without activating the window, touching the user's layout or opening any application.
@MainActor enum SmokeCheck {
    static func run(export: String?) throws {
        let apps = Catalog.scan()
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
        if let calendar = view.apps["com.apple.iCal"] {
            print("Calendar → " + calendar.name)
        }
        if FileManager.default.fileExists(atPath: "/Applications/Safari.app") {
            precondition(view.apps["com.apple.Safari"] != nil, "System browser missing")
        }
        precondition(!apps.isEmpty && Set(board.allIDs) == Set(apps.map(\.id)))
        precondition(view.cells.count == board.pages.first?.count)
        try snapshot(view, to: export, name: "grid")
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
            let arrow = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                         timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                         characters: "", charactersIgnoringModifiers: "", isARepeat: false,
                                         keyCode: 124)!
            window.sendEvent(arrow)
            precondition(view.activePage == 1)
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
        }
        if let sample = apps.first {
            view.search.stringValue = sample.name
            view.searchChanged()
            precondition(view.cells.first?.label == sample.name)
            view.clearSearch()
            view.rebuild()
        }
        let singles = board.tiles.filter { !$0.isFolder }
        if singles.count > 1 {
            let a = singles[0].id, b = singles[1].id
            view.drag.target = b
            view.commitDrop(a)
            precondition(view.folderID != nil && view.cells.count == 2)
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
        print("PASS · \(apps.count) apps · \(board.pages.count) pages · keys · transfers · search · group · rename · extract · persistence")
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
