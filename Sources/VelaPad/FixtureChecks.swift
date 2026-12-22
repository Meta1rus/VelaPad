import AppKit

extension SmokeCheck {
    static func watchFixture() throws {
        let files = FileManager.default
        let unique = UUID().uuidString
        let root = files.temporaryDirectory.resolvingSymlinksInPath().appending(path: "VelaPad-\(unique)")
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let source = root.appending(path: "New.app.download", directoryHint: .isDirectory)
        let ready = root.appending(path: "New.app", directoryHint: .isDirectory)
        let id = "io.github.Meta1rus.VelaPad.fixture." + unique
        try makeFixture(at: source, id: id)
        let access = InstallMonitor()
        access.observeDownloads(root)
        precondition(access.accessPending)
        let until = Date().addingTimeInterval(2)
        while access.accessPending && Date() < until {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        precondition(access.readableDownloads == root)
        access.observeDownloads(root)
        access.observeDownloads(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        precondition(!access.accessPending && access.readableDownloads == nil)
        access.stop()
        print("PASS · background access · ignored stale access callback after disabling Downloads")
        let observer = AppFolderObserver()
        var found = false
        var callbacks = 0
        observer.start([root]) {
            callbacks += 1
            found = Catalog.scan(directories: [], downloadFolder: root).contains { $0.id == id }
        }
        defer { observer.stop() }
        func awaitChange(_ expected: Bool) throws {
            let deadline = Date().addingTimeInterval(6)
            while found != expected && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            guard found == expected else { throw CocoaError(.fileReadUnknown) }
        }
        let started = Date()
        try files.moveItem(at: source, to: ready)
        try awaitChange(true)
        let delay = Date().timeIntervalSince(started)
        try files.moveItem(at: ready, to: source)
        try awaitChange(false)
        print(String(format: "PASS · filesystem added app in %.2fs and noticed removal · %d callbacks", delay, callbacks))
    }

    /// An inert, uniquely named package for local filesystem checks. Never launched.
    static func makeFixture(at url: URL, id: String) throws {
        let files = FileManager.default
        let contents = url.appending(path: "Contents")
        let bin = contents.appending(path: "MacOS")
        try files.createDirectory(at: bin, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": id, "CFBundleName": "VelaPad Check",
                    "CFBundleExecutable": "Placeholder", "CFBundlePackageType": "APPL"]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contents.appending(path: "Info.plist"))
        let inert = bin.appending(path: "Placeholder")
        try Data(id.utf8).write(to: inert)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: inert.path)
    }

    static func recycleFixture() throws {
        let files = FileManager.default
        let unique = UUID().uuidString
        let root = files.temporaryDirectory.resolvingSymlinksInPath().appending(path: "VelaPad-\(unique)")
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let url = root.appending(path: "VelaPad-Test-\(unique).app", directoryHint: .isDirectory)
        let id = "io.github.Meta1rus.VelaPad.fixture." + unique
        try makeFixture(at: url, id: id)
        let app = Catalog.read(url)!
        precondition(!app.canTrash && !app.store)
        let link = root.appending(path: "Link.app")
        try files.createSymbolicLink(at: link, withDestinationURL: url)
        precondition(!TrashRequest.permitted(link, in: [root]))
        let stale = TrashRequest(app, roots: [root])!
        try files.moveItem(at: url, to: root.appending(path: "Previous.app"))
        try makeFixture(at: url, id: id)
        do {
            try stale.recycle()
            preconditionFailure("Accepted a replaced bundle")
        } catch TrashRequest.Failure.changed { }
        guard let request = TrashRequest(app, roots: [root]), let trashed = try request.recycle(),
              !files.fileExists(atPath: url.path), trashed.lastPathComponent.contains(unique) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try files.moveItem(at: trashed, to: url)
        let restored = try Data(contentsOf: url.appending(path: "Contents/MacOS/Placeholder"))
        precondition(restored == Data(id.utf8))
        print("PASS · rejected a link and replacement · recycled and restored only the temporary test app")
    }

    static func downloadFixture() throws {
        let files = FileManager.default
        let unique = UUID().uuidString
        let root = files.temporaryDirectory.resolvingSymlinksInPath().appending(path: "VelaPad-\(unique)")
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let downloads = root.appending(path: "Downloads", directoryHint: .isDirectory)
        let applications = root.appending(path: "Applications", directoryHint: .isDirectory)
        let id = "io.github.Meta1rus.VelaPad.fixture." + unique
        let working = downloads.appending(path: "New.app.download", directoryHint: .isDirectory)
        let done = downloads.appending(path: "New.app", directoryHint: .isDirectory)
        let installed = applications.appending(path: "New.app", directoryHint: .isDirectory)
        func scan() -> [Application] {
            Catalog.scan(directories: [applications], downloadFolder: downloads)
        }
        try makeFixture(at: working, id: id)
        try Data().write(to: downloads.appending(path: "Ignore.dmg"))
        precondition(scan().isEmpty)
        try files.moveItem(at: working, to: done)
        precondition(scan().map(\.id) == [id])
        precondition(Catalog.scan(directories: [applications]).isEmpty)
        try makeFixture(at: installed, id: id)
        precondition(scan().map { $0.url.resolvingSymlinksInPath().path } == [installed.resolvingSymlinksInPath().path])
        try files.removeItem(at: done)
        precondition(scan().map { $0.url.resolvingSymlinksInPath().path } == [installed.resolvingSymlinksInPath().path])
        print("PASS · ignored partial download and disk image · picked up .app · installed copy wins")
    }
}
