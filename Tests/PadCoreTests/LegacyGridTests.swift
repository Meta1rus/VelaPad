import Foundation
import SQLite3
import Testing
@testable import PadCore

@Test func keepOneSystemFolderWhenRestoringACustomizedGrid() {
    let old = Tile(folder: "Другие", children: ["a", "b", "c"], id: "folder:legacy:8")
    let current = Tile(folder: "Другие", children: ["d", "e"], id: Board.otherID)
    var board = Board(restoring: [[Tile("x"), old], [current, Tile("y")]])
    board.linkLegacyFolder(Board.otherID, names: ["Other", "Другие"])
    let linked = board
    board.linkLegacyFolder(Board.otherID, names: ["Other", "Другие"])
    #expect(board == linked)
    #expect(board.pages.map { $0.map(\.id) } == [["x", Board.otherID], ["y"]])
    #expect(board.tile(Board.otherID)?.children == ["a", "b", "c", "d", "e"])
    let renamed = Tile(folder: "My tools", children: ["z"], id: Board.otherID)
    var manual = Board(restoring: [[old, renamed]])
    manual.linkLegacyFolder(Board.otherID, names: ["Другие"])
    #expect(manual.tiles == [old, renamed])
}

private func withOldGrid(_ body: (URL) throws -> Void) throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("VelaPad fixture \(UUID()).db")
    defer { try? FileManager.default.removeItem(at: url) }
    var db: OpaquePointer?
    let opened = sqlite3_open(url.path, &db)
    try #require(opened == SQLITE_OK)
    let sql = """
        CREATE TABLE dbinfo (key TEXT, value TEXT);
        INSERT INTO dbinfo VALUES ('launchpad_root', '42');
        CREATE TABLE items (rowid INTEGER PRIMARY KEY, type INTEGER, parent_id INTEGER, ordering INTEGER);
        CREATE TABLE apps (item_id INTEGER, bundleid TEXT);
        CREATE TABLE "groups" (item_id INTEGER, title TEXT);
        INSERT INTO items VALUES (1,3,42,1), (2,3,42,0), (3,3,99,0),
            (4,2,2,1), (5,3,4,0), (6,3,4,1), (7,4,5,0), (8,4,6,0),
            (9,4,2,0), (10,4,1,1), (11,4,3,0), (12,4,1,0), (13,4,1,2);
        INSERT INTO apps VALUES (7,'util1'), (8,'util2'), (9,'Mail'), (10,'new'),
            (11,'ignored-root'), (12,'removed'), (13,'Mail');
        INSERT INTO "groups" VALUES (4,'Утилиты');
        """
    let code = sqlite3_exec(db, sql, nil, nil, nil)
    sqlite3_close(db)
    try #require(code == SQLITE_OK)
    try body(url)
}

@Test func importSelectedRootAndFolderPagesWithoutWriting() throws {
    try withOldGrid { url in
        let original = try Data(contentsOf: url)
        let result = try LegacyGrid(at: url, installed: ["mail", "util2", "new", "util1", "extra", "ignored-root"],
                                    defaultTitle: "Folder", groups: ["util1": Board.otherID, "util2": Board.otherID])
        #expect(result.matched == 4 && result.missing == 1 && result.folders == 1)
        #expect(result.board.pages.map { $0.map(\.id) } == [["mail", Board.otherID], ["new"]])
        #expect(result.board.tile(Board.otherID)?.children == ["util1", "util2"])
        #expect(result.board.tile(Board.otherID)?.title == "Утилиты")
        #expect(try Data(contentsOf: url) == original)
        for suffix in ["-wal", "-shm", "-journal"] {
            #expect(!FileManager.default.fileExists(atPath: url.path + suffix))
        }
    }
}

@Test func importRejectsAnUnusableSource() throws {
    try withOldGrid { url in
        #expect(throws: LegacyGrid.Failure.noMatches) {
            _ = try LegacyGrid(at: url, installed: ["absent"], defaultTitle: "Folder")
        }
        let wal = URL(fileURLWithPath: url.path + "-wal")
        defer { try? FileManager.default.removeItem(at: wal) }
        try Data([1]).write(to: wal)
        #expect(throws: LegacyGrid.Failure.activeJournal) {
            _ = try LegacyGrid(at: url, installed: ["Mail"], defaultTitle: "Folder")
        }
    }
}
