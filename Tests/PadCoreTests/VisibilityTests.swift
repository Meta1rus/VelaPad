import Foundation
import Testing
@testable import PadCore

@Test func hidingChildrenAndLastItemRestoresTheirExactFolder() throws {
    let folder = Tile(folder: "Projects", children: ["a", "b", "c"])
    var board = Board(restoring: [[Tile("x")], [folder], [Tile("y")]])
    let before = board
    #expect(board.hide(folder.id) == nil)
    let saved = ["x","a","b","c","y"].compactMap { board.hide($0) }
    #expect(board.pages.isEmpty)
    let places = try JSONDecoder().decode([HiddenTile].self, from: JSONEncoder().encode(saved))
    for place in places.reversed() { board.reveal(place); board.reveal(place) }
    #expect(board == before)
}

@Test func hiddenAppsCanReturnAfterGridAndFolderChanges() {
    var board = Board(restoring: [[Tile("a"), Tile("b"), Tile("c"), Tile("d")]])
    let hidden = board.hide("b")!
    board.resize(GridSize(columns: 1, rows: 2), currentPage: 0)
    board.reconcile(["a","c","d","new"])
    board.reveal(hidden)
    #expect(board.allIDs == ["a","b","c","d","new"])
    #expect(board.pages.allSatisfy { $0.count <= 2 })
}
