import Foundation
import PadCore

func tr(_ english: String, _ russian: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("ru") == true ? russian : english
}

struct Application: Equatable {
    let id: String
    let url: URL
    let name: String
    let aliases: [String]
    let category: String
    let store: Bool

    var indexEntry: IndexEntry { IndexEntry(id: id, name: name, aliases: aliases) }

    func entry(label: String?) -> IndexEntry {
        guard let label else { return indexEntry }
        return IndexEntry(id: id, name: label, aliases: [name] + aliases)
    }

    var group: (id: String, name: String)? {
        if store, category == "public.app-category.games" || category.hasSuffix("-games") {
            return (Board.gamesID, tr("Games", "Игры"))
        }
        if url.path.hasPrefix("/System/Applications/Utilities/") ||
            url.path.hasPrefix("/System/Library/CoreServices/Applications/") {
            return (Board.otherID, tr("Other", "Другие"))
        }
        return nil
    }

    var canTrash = false
}

enum Catalog {
    static let installRoots = [URL(fileURLWithPath: "/Applications", isDirectory: true),
                               FileManager.default.homeDirectoryForCurrentUser
                                .appendingPathComponent("Applications", isDirectory: true)]
    static let roots = installRoots + ["/System/Applications", "/System/Library/CoreServices/Applications"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }
    static var downloads: URL? {
        let enabled = UserDefaults.standard.object(forKey: "watchDownloads") as? Bool ?? true
        return enabled ? URL.downloadsDirectory : nil
    }

    static var removalRoots: [URL] { installRoots + [URL.downloadsDirectory] }
    static let incomplete = Set(["download", "crdownload", "part", "partial", "tmp"])

    static func read(_ url: URL) -> Application? {
        guard url.isFileURL, url.pathExtension.lowercased() == "app",
              let bundle = Bundle(url: url), let info = bundle.infoDictionary,
              let executable = bundle.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path),
              (info["LSBackgroundOnly"] as? NSNumber)?.boolValue != true else { return nil }

        let id = bundle.bundleIdentifier.flatMap { $0.isEmpty ? nil : $0 } ?? "path:" + url.path
        guard id != "io.github.Meta1rus.VelaPad",
              id != Bundle.main.bundleIdentifier, id != "com.apple.apps.launcher",
              !id.hasPrefix("folder:") else { return nil }
        let base = url.deletingPathExtension().lastPathComponent
        var name = (bundle.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
            ?? FileManager.default.displayName(atPath: url.path)
        if name.lowercased().hasSuffix(".app") { name.removeLast(4) }
        let aliases = [base, info["CFBundleName"] as? String, info["CFBundleDisplayName"] as? String]
            .compactMap { $0 }.filter { !$0.isEmpty && $0 != name }
        let receipt = url.appendingPathComponent("Contents/_MASReceipt/receipt")
        return Application(id: id, url: url, name: name.isEmpty ? base : name, aliases: aliases,
                           category: info["LSApplicationCategoryType"] as? String ?? "",
                           store: FileManager.default.fileExists(atPath: receipt.path),
                           canTrash: TrashRequest.permitted(url, in: removalRoots))
    }

    static func scan(extras: [URL] = [], directories: [URL] = roots, downloadFolder: URL? = nil) -> [Application] {
        var unique: [String: Application] = [:]
        func visit(_ url: URL) {
            guard let item = read(url), unique[item.id] == nil else { return }
            unique[item.id] = item
        }
        for root in directories {
            guard let files = FileManager.default.enumerator(at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in files {
                if url.pathExtension.lowercased() == "app" {
                    files.skipDescendants()
                    visit(url)
                } else if files.level >= 6 || incomplete.contains(url.pathExtension.lowercased()) {
                    files.skipDescendants()
                }
            }
        }
        // The system browser is a Cryptex link and can be omitted by directory enumeration.
        if directories.contains(installRoots[0]) {
            visit(URL(fileURLWithPath: "/Applications/Safari.app", isDirectory: true))
        }
        extras.forEach(visit)
        // Prefer installed copies. Only examine completed top-level .app bundles
        // here, never recursively search personal files or open downloaded archives.
        if let downloadFolder, let entries = try? FileManager.default.contentsOfDirectory(
            at: downloadFolder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for url in entries where url.pathExtension.lowercased() == "app" {
                guard let attributes = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]),
                      attributes.isDirectory == true, attributes.isSymbolicLink != true else { continue }
                visit(url)
            }
        }
        return unique.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // Familiar first page on a clean installation. User order always wins on subsequent scans.
    static func update(_ board: inout Board, using apps: [Application]) {
        board.linkLegacyFolder(Board.otherID, names: ["Other", "Другие"])
        board.linkLegacyFolder(Board.gamesID, names: ["Games", "Игры"])
        let first = ["Safari", "Mail", "Contacts", "Calendar", "Reminders", "Notes", "FaceTime",
                     "Messages", "Maps", "FindMy", "Photo Booth", "Photos", "Preview", "Music",
                     "Podcasts", "TV", "VoiceMemos", "News", "Stocks", "Books", "App Store",
                     "System Settings", "Freeform", "Calculator", "Dictionary", "Shortcuts",
                     "Home", "Clock", "Weather", "Passwords", "TextEdit", "QuickTime Player"]
        let priority = Dictionary(uniqueKeysWithValues: first.enumerated().map { ($1, $0) })
        func rank(_ app: Application) -> Int {
            let path = app.url.resolvingSymlinksInPath().path
            if !path.hasPrefix("/System/") { return first.count + 3 }
            if app.group != nil { return first.count }
            return priority[app.url.deletingPathExtension().lastPathComponent] ?? first.count + 1
        }
        let ordered = apps.map { (rank($0), $0) }.sorted { $0.0 < $1.0 }.map { $0.1.id }
        let groups = Dictionary(uniqueKeysWithValues: apps.compactMap { app in app.group.map { (app.id, $0) } })
        board.reconcile(ordered, groups: groups)
    }

    static func legacyLayout(for apps: [Application]) throws -> (LegacyGrid, Board) {
        guard let url = LegacyGrid.location else { throw LegacyGrid.Failure.unavailable }
        let groups = Dictionary(uniqueKeysWithValues: apps.compactMap { app in app.group.map { (app.id, $0.id) } })
        let grid = try LegacyGrid(at: url, installed: apps.map(\.id), defaultTitle: tr("Folder", "Папка"),
                                  groups: groups)
        var board = grid.board
        update(&board, using: apps)
        return (grid, board)
    }
}

struct SavedLayout: Codable, Equatable {
    var board = Board()
    var extras: [URL] = []
    var page = 0
    var labels: [String: String]?
    var hidden: [HiddenTile]?
    var hiddenIDs: Set<String> { Set(hidden?.map(\.id) ?? []) }

    mutating func setHidden(_ desired: Set<String>, installed: Set<String>) {
        var places = hidden ?? []
        for place in places.reversed() where !desired.contains(place.id) && installed.contains(place.id) {
            board.reveal(place)
        }
        places.removeAll { !desired.contains($0.id) }
        for id in board.allIDs.reversed() where desired.contains(id) {
            if let place = board.hide(id) { places.append(place) }
        }
        hidden = places.isEmpty ? nil : places
        page = min(page, max(0, board.pages.count - 1))
    }

    mutating func rename(_ app: Application, to value: String) {
        let line = value.components(separatedBy: .newlines).joined(separator: " ")
        let title = String(line.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        var overrides = labels ?? [:]
        overrides[app.id] = title.isEmpty || title == app.name ? nil : title
        labels = overrides.isEmpty ? nil : overrides
    }
    // Omit empty marks so existing layout files stay byte-for-byte unchanged.
    private(set) var newInstalls: [String]?

    mutating func markInstalls(_ current: [Application], running: Set<String>) {
        let previous = Set(board.allIDs).union(hiddenIDs)
        let store = Set(current.filter(\.store).map(\.id))
        var marked = Set(newInstalls ?? []).intersection(store)
        if !previous.isEmpty { marked.formUnion(store.subtracting(previous)) }
        marked.subtract(running)
        newInstalls = marked.isEmpty ? nil : marked.sorted()
    }

    @discardableResult
    mutating func markOpened(_ id: String) -> Bool {
        guard let i = newInstalls?.firstIndex(of: id) else { return false }
        newInstalls?.remove(at: i)
        if newInstalls?.isEmpty == true { newInstalls = nil }
        return true
    }

    static var location: URL {
        URL.applicationSupportDirectory.appending(path: "VelaPad/Layout.json")
    }

    static func backups(for url: URL) -> URL {
        url.deletingLastPathComponent().appending(path: "Backups", directoryHint: .isDirectory)
    }

    static func latestBackup(for url: URL) -> URL? {
        let files = try? FileManager.default.contentsOfDirectory(at: backups(for: url),
                                                                 includingPropertiesForKeys: nil)
        return files?.filter { $0.lastPathComponent.hasPrefix("Launchpad-") && $0.pathExtension == "json" }
            .max { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func read(at url: URL = location) throws -> SavedLayout {
        guard FileManager.default.fileExists(atPath: url.path) else { return SavedLayout() }
        return try JSONDecoder().decode(SavedLayout.self, from: Data(contentsOf: url))
    }

    func write(at url: URL = location) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
