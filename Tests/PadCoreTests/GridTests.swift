import Foundation
import Testing
@testable import PadCore

@Test func resizePreservesFoldersOrderingAnchorAndStoredChoice() throws {
    var board = Board()
    let ids = (0..<155).map { "app-\($0)" }
    board.reconcile(ids)
    let folder = board.group(ids[1], onto: ids[0], title: "Work")
    let tiles = board.tiles
    let first = board.pages[2][0]
    let page = board.resize(GridSize(columns: 4, rows: 3), currentPage: 2)
    #expect(board.pages[page].contains(first))
    #expect(board.tiles == tiles)
    #expect(board.pages.allSatisfy { $0.count <= 12 })
    #expect(board.tile(folder!)?.children == [ids[0],ids[1]])
    let data = try JSONEncoder().encode(board)
    #expect(try JSONDecoder().decode(Board.self, from: data) == board)
    board.move(ids.last!, page: 0, slot: 1)
    board.dissolve(folder!)
    board.reconcile(ids + ["last"])
    #expect(board.pages.allSatisfy { $0.count <= 12 })
    #expect(Set(board.allIDs) == Set(ids + ["last"]))
}

@Test func legacyBreaksAndGridBounds() throws {
    let legacy = Data(#"{"pages":[[{"id":"a","children":[]}],[{"id":"b","children":[]}]]}"#.utf8)
    var board = try JSONDecoder().decode(Board.self, from: legacy)
    #expect(board.grid == GridSize())
    #expect(board.resize(GridSize(), currentPage: 1) == 1)
    #expect(board.pages.count == 2)
    for columns in GridSize.columnRange {
        for rows in GridSize.rowRange {
            let size = GridSize(columns: columns, rows: rows)
            board.resize(size, currentPage: 100)
            #expect(board.pages.allSatisfy { !$0.isEmpty && $0.count <= size.capacity })
            #expect(board.allIDs == ["a","b"])
        }
    }
    let corrupt = Data(#"{"columns":0,"rows":900}"#.utf8)
    #expect(try JSONDecoder().decode(GridSize.self, from: corrupt).capacity == 8)
}
