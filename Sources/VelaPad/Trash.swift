import AppKit

/// Authorize one bundle at the location shown in the confirmation dialog.
/// Re-check it just before recycling, including replacement during the prompt.
struct TrashRequest {
    let app: Application
    private let roots: [URL]
    private let device: dev_t
    private let inode: ino_t

    static func permitted(_ url: URL, in roots: [URL]) -> Bool {
        guard url.isFileURL, url.pathExtension.lowercased() == "app",
              !url.path.hasPrefix("/System/"), url.path != Bundle.main.bundleURL.path,
              url.standardizedFileURL.path == url.path,
              let root = roots.first(where: { url.path.hasPrefix($0.path + "/") }),
              url.resolvingSymlinksInPath().path == url.path,
              FileManager.default.isDeletableFile(atPath: url.path) else { return false }
        var parent = url.deletingLastPathComponent()
        while parent.path != root.path {
            guard parent.path.hasPrefix(root.path + "/"),
                  let values = try? parent.resourceValues(forKeys: [.isPackageKey]),
                  values.isPackage == false else { return false }
            parent.deleteLastPathComponent()
        }
        return true
    }

    init?(_ app: Application, roots: [URL] = Catalog.removalRoots) {
        var item = stat()
        guard Self.permitted(app.url, in: roots),
              lstat(app.url.path, &item) == 0, (item.st_mode & S_IFMT) == S_IFDIR,
              Catalog.read(app.url)?.id == app.id else { return nil }
        self.app = app
        self.roots = roots
        device = item.st_dev
        inode = item.st_ino
    }

    var running: Bool {
        NSWorkspace.shared.runningApplications.contains { process in
            process.bundleIdentifier == app.id || process.bundleURL?.path == app.url.path
        }
    }

    enum Failure: LocalizedError {
        case changed, running
        var errorDescription: String? {
            switch self {
            case .changed:
                return tr("The app changed or is no longer available. Refresh and try again.",
                          "Приложение изменилось или стало недоступно. Обновите сетку и повторите попытку.")
            case .running:
                return tr("Quit the app before moving it to the Trash.",
                          "Завершите приложение перед переносом в Корзину.")
            }
        }
    }

    @discardableResult
    func recycle() throws -> URL? {
        guard let latest = TrashRequest(app, roots: roots),
              latest.device == device, latest.inode == inode else { throw Failure.changed }
        guard !latest.running else { throw Failure.running }
        var destination: NSURL?
        try FileManager.default.trashItem(at: app.url, resultingItemURL: &destination)
        return destination as URL?
    }
}
