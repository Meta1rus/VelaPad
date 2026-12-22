import AppKit
import PadCore

// Watch local installation directories. Updates from publishers that opt into
// Foundation file progress can also be paused or resumed if the publisher allows it.
@MainActor final class InstallMonitor {
    private weak var app: App?
    private let observer = AppFolderObserver()
    private var downloadSource: DispatchSourceFileSystemObject?
    private var downloadGeneration = 0
    private var settling: DispatchWorkItem?
    private(set) var readableDownloads: URL?
    private(set) var accessPending = false
    private var subscribers: [Any] = []
    private var operations: [UUID: Progress] = [:]
    private var tick: Timer?
    private var refresh: DispatchWorkItem?
    private var launchObserver: NSObjectProtocol?

    func start(_ app: App) {
        self.app = app
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak app] note in
            MainActor.assumeIsolated {
                guard app?.pad.layoutState.newInstalls != nil,
                      let running = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let id = running.bundleIdentifier else { return }
                app?.pad.markOpened(id)
            }
        }
        observer.start(Catalog.installRoots) { [weak self] in self?.app?.rescan() }
        observeDownloads()
        for directory in Catalog.installRoots {
            subscribe(directory)
        }
    }

    // macOS may keep open(2) waiting while the user considers the Downloads
    // permission. Never make launching, a gesture or the installed catalog wait.
    func observeDownloads(_ folder: URL? = Catalog.downloads) {
        stopDownloads()
        guard let folder else { return }
        let token = downloadGeneration
        accessPending = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let fd = open(folder.path, O_RDONLY | O_DIRECTORY)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.downloadGeneration == token else {
                    if fd >= 0 { Darwin.close(fd) }
                    return
                }
                self.accessPending = false
                guard fd >= 0 else { return }
                self.readableDownloads = folder
                let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                    eventMask: [.write, .rename, .delete, .extend], queue: .main)
                source.setEventHandler { [weak self] in
                    guard let self else { return }
                    self.scheduleScan()
                    // Copying a bundle in place may populate Contents after its
                    // parent directory has already announced the new entry.
                    self.settling?.cancel()
                    let retry = DispatchWorkItem { [weak self] in self?.app?.rescan() }
                    self.settling = retry
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: retry)
                }
                source.setCancelHandler { Darwin.close(fd) }
                self.downloadSource = source
                source.resume()
                self.app?.rescan()
            }
        }
    }

    private func stopDownloads() {
        downloadGeneration &+= 1
        downloadSource?.cancel()
        downloadSource = nil
        settling?.cancel()
        settling = nil
        readableDownloads = nil
        accessPending = false
    }

    private func subscribe(_ directory: URL) {
        let token = Progress.addSubscriber(forFileURL: directory) { [weak self] operation in
            guard let url = operation.fileURL, url.pathExtension.lowercased() == "app",
                  url.deletingLastPathComponent().path == directory.path else { return nil }
            let id = UUID()
            DispatchQueue.main.async {
                self?.operations[id] = operation
                self?.synchronize()
            }
            return { [weak self] in
                DispatchQueue.main.async {
                    self?.operations[id] = nil
                    self?.synchronize()
                    self?.scheduleScan()
                }
            }
        }
        subscribers.append(token)
    }

    private func scheduleScan() {
        refresh?.cancel()
        let next = DispatchWorkItem { [weak self] in
            self?.app?.rescan()
        }
        refresh = next
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: next)
    }

    private func synchronize() {
        guard let app else { return }
        let current = operations.values.filter { !$0.isCancelled && !$0.isFinished }
        if current.isEmpty {
            tick?.invalidate()
            tick = nil
            NSApp.dockTile.badgeLabel = nil
        } else {
            NSApp.dockTile.badgeLabel = String(current.count)
            if tick == nil {
                tick = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.synchronize() }
                }
            }
        }
        app.pad.showTransfers(Array(current))
    }

    func stop() {
        if let launchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(launchObserver)
            self.launchObserver = nil
        }
        tick?.invalidate()
        refresh?.cancel()
        observer.stop()
        stopDownloads()
        subscribers.forEach { Progress.removeSubscriber($0) }
        subscribers.removeAll()
    }
}

extension LauncherView {
    func showTransfers(_ current: [Progress]) {
        let oldPending = pending
        let oldIDs = Set(transfers.keys)
        transfers = [:]
        pending = [:]
        for progress in current {
            guard let url = progress.fileURL else { continue }
            if let app = apps.values.first(where: { $0.url.path == url.path }) {
                transfers[app.id] = progress
            } else {
                let id = "install:" + url.path
                pending[id] = Application(id: id, url: url, name: url.deletingPathExtension().lastPathComponent,
                                          aliases: [], category: "", store: false)
                transfers[id] = progress
            }
        }
        if oldPending != pending || oldIDs != Set(transfers.keys) {
            if drag.source == nil { rebuild() }
        } else {
            for cell in cells where cell.progress != nil { cell.invalidateArtwork() }
        }
    }

    func cancelInstall(_ operation: Progress) {
        guard operation.isCancellable, !operation.isFinished else { return }
        inDialog = true
        defer { inDialog = false }
        let dialog = NSAlert()
        dialog.messageText = tr("Cancel this transfer?", "Отменить эту загрузку?")
        dialog.informativeText = operation.fileURL?.path ?? operation.localizedDescription
        dialog.addButton(withTitle: tr("Keep", "Продолжить"))
        dialog.addButton(withTitle: tr("Cancel transfer", "Отменить загрузку"))
        if runDialog(dialog) == .alertSecondButtonReturn { operation.cancel() }
    }
}
