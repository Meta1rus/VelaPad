import Foundation
import SQLite3

/// Read only the old grid order, folder labels and bundle identifiers.
/// The legacy file, its icon cache and its journal are never updated.
package struct LegacyGrid {
    package enum Failure: Error { case unavailable, activeJournal, unsupported, noMatches }

    package let board: Board
    package let missing: Int
    package var matched: Int { board.allIDs.count }
    package var folders: Int { board.tiles.filter(\.isFolder).count }

    package static var location: URL? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = confstr(_CS_DARWIN_USER_DIR, &buffer, buffer.count)
        guard length > 1, length <= buffer.count else { return nil }
        return URL(fileURLWithPath: String(cString: buffer), isDirectory: true)
            .appending(path: "com.apple.dock.launchpad/db/db")
    }

    // Only the active root belongs on screen. Folders contain their own pages.
    // Preserve each level's explicit ordering even if there are gaps after removal.
    private static let query = """
        SELECT page.rowid, tile.rowid, tile.type, g.title, a.bundleid
          FROM items AS page
          JOIN items AS tile ON tile.parent_id=page.rowid AND tile.type IN (2,4)
          LEFT JOIN "groups" AS g ON tile.type=2 AND g.item_id=tile.rowid
          LEFT JOIN items AS sub ON tile.type=2 AND sub.parent_id=tile.rowid AND sub.type=3
          LEFT JOIN items AS child ON child.parent_id=sub.rowid AND child.type=4
          JOIN apps AS a ON a.item_id=CASE WHEN tile.type=4 THEN tile.rowid ELSE child.rowid END
         WHERE page.type=3 AND page.parent_id=(
           SELECT CAST(value AS INTEGER) FROM dbinfo WHERE key='launchpad_root' LIMIT 1
         )
         ORDER BY page.ordering, page.rowid, tile.ordering, tile.rowid,
                  sub.ordering, sub.rowid, child.ordering, child.rowid
        """

    package init(at url: URL, installed: [String], defaultTitle: String,
                 groups: [String: String] = [:]) throws {
        let files = FileManager.default
        guard url.isFileURL, files.isReadableFile(atPath: url.path) else { throw Failure.unavailable }
        for suffix in ["-wal", "-journal"] {
            if let attrs = try? files.attributesOfItem(atPath: url.path + suffix),
               let bytes = attrs[.size] as? NSNumber, bytes.int64Value > 0 { throw Failure.activeJournal }
        }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let options = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
        guard sqlite3_open_v2(url.absoluteString + "?immutable=1", &db, options, nil) == SQLITE_OK,
              sqlite3_db_readonly(db, "main") == 1 else { throw Failure.unavailable }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, Self.query, -1, &statement, nil) == SQLITE_OK else {
            throw Failure.unsupported
        }
        func column(_ index: Int32) -> String? {
            guard let text = sqlite3_column_text(statement, index) else { return nil }
            return String(cString: text)
        }
        let known = Set(installed)
        let byName = Dictionary(grouping: installed, by: { $0.lowercased() })
        var pages = [[Tile]]()
        var page: Int64?
        var seen = Set<String>(), missing = Set<String>()
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            defer { status = sqlite3_step(statement) }
            guard let raw = column(4), !raw.isEmpty else { continue }
            let candidates = byName[raw.lowercased()] ?? []
            guard let id = known.contains(raw) ? raw : (candidates.count == 1 ? candidates.first : nil) else {
                missing.insert(raw)
                continue
            }
            guard seen.insert(id).inserted else { continue }
            let nextPage = sqlite3_column_int64(statement, 0)
            if page != nextPage { page = nextPage; pages.append([]) }
            let p = pages.count - 1
            if sqlite3_column_int(statement, 2) == 4 {
                pages[p].append(Tile(id))
            } else {
                let folder = "folder:legacy:" + String(sqlite3_column_int64(statement, 1))
                if pages[p].last?.id != folder {
                    let label = column(3)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    pages[p].append(Tile(folder: label.isEmpty ? defaultTitle : label, children: [], id: folder))
                }
                let i = pages[p].count - 1
                pages[p][i].children.append(id)
            }
        }
        guard status == SQLITE_DONE else { throw Failure.unsupported }
        guard !seen.isEmpty else { throw Failure.noMatches }
        // Reuse an old utilities or games folder for later installs instead of duplicating it.
        var linked = Set<String>()
        for p in pages.indices {
            for i in pages[p].indices where pages[p][i].isFolder {
                let tile = pages[p][i]
                let matches = Dictionary(grouping: tile.children.compactMap { groups[$0] }, by: { $0 })
                guard let group = matches.first(where: { $0.value.count * 2 > tile.children.count }),
                      linked.insert(group.key).inserted else { continue }
                pages[p][i] = Tile(folder: tile.title ?? defaultTitle, children: tile.children, id: group.key)
            }
        }
        self.board = Board(restoring: pages)
        self.missing = missing.count
    }
}
