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

@Test func restoringHiddenPagesFollowsNeighborsAfterResizing() throws {
    let ids = (0..<103).map { "app.\($0)" }
    for size in [GridSize(columns: 3, rows: 2), GridSize(columns: 12, rows: 8), GridSize(columns: 1, rows: 1)] {
        var board = Board()
        board.reconcile(ids)
        _ = board.group(ids[13], onto: ids[14], title: "Work")
        let original = board.tiles
        let places = board.allIDs.reversed().compactMap { board.hide($0) }
        let encoded = try JSONEncoder().encode(places)
        board.resize(size, currentPage: 0)
        for place in try JSONDecoder().decode([HiddenTile].self, from: encoded).reversed() { board.reveal(place) }
        #expect(board.tiles == original)
        #expect(board.pages.allSatisfy { $0.count <= size.capacity })
    }
}
