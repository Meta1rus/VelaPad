import Foundation
import Testing
@testable import PadCore

private let ids = (0..<77).map(String.init)

@Test func pagesAndOverflow() {
    var board = Board()
    board.reconcile(ids)
    #expect(board.pages.map(\.count) == [35, 35, 7])
    board.move("75", page: 0, slot: 1)
    #expect(board.pages[1].first?.id == "34")
    #expect(board.pages[2].first?.id == "69")
    board.move("0", page: 3, slot: 0)
    board.reconcile(ids + ["78"])
    #expect(board.pages.map(\.count) == [34, 35, 7, 2])
    #expect(board.pages[3].map(\.id) == ["0", "78"])
}

@Test func folderLifecycle() throws {
    var board = Board()
    board.reconcile(["a", "b", "c", "d"])
    let newFolder = board.group("a", onto: "b", title: "Test")
    let f = try #require(newFolder)
    #expect(board.group("c", onto: f, title: "") == f)
    board.rename(f, to: " Work ")
    board.rename(f, to: " ")
    board.reorder("c", inFolder: f, slot: 0)
    #expect(board.tile(f)?.title == "Work")
    #expect(board.tile(f)?.children == ["c", "b", "a"])
    #expect(board.group(f, onto: "d", title: "Invalid") == nil)
    board.move("a", page: 0, slot: 2)
    #expect(board.pages[0].last?.id == "a")
    board.move("b", page: 1, slot: 0)
    board.move("c", page: 1, slot: 1)
    #expect(board.tile(f) == nil)
    #expect(board.allIDs == ["d", "a", "b", "c"])
}

@Test func automaticGroups() throws {
    var board = Board()
    let groups = ["game": (Board.gamesID, "Games"), "more": (Board.gamesID, "Games")]
    board.reconcile(["game", "app"], groups: groups)
    board.rename(Board.gamesID, to: "Play")
    board.reconcile(["game", "app", "more", "more"], groups: groups)
    #expect(board.tile(Board.gamesID)?.title == "Play")
    #expect(board.tile(Board.gamesID)?.children == ["game", "more"])
    board.dissolve(Board.gamesID)
    board.reconcile(["app", "more"], groups: groups)
    #expect(board.tiles.map(\.id) == ["more", "app"])
    let data = try JSONEncoder().encode(board)
    #expect(try JSONDecoder().decode(Board.self, from: data) == board)
}

@Test func searchAndAliases() {
    let index = [IndexEntry(id: "1", name: "Snap"),
                 IndexEntry(id: "2", name: "Apple TV"),
                 IndexEntry(id: "3", name: "Терминал", aliases: ["Terminal"]),
                 IndexEntry(id: "4", name: "Café")]
    #expect(IndexEntry.matches("aP", in: index) == ["2", "1"])
    #expect(IndexEntry.matches("AT", in: index) == ["2"])
    #expect(IndexEntry.matches(" TeRm ", in: index) == ["3"])
    #expect(IndexEntry.matches("тер", in: index) == ["3"])
    #expect(IndexEntry.matches("cafe", in: index) == ["4"])
}

@Test func fourFingerPinchAndSpread() {
    var pinch = Pinch()
    func square(_ r: Double, offset: Double = 0) -> [CGPoint] {
        [CGPoint(x: offset + r, y: r), CGPoint(x: offset - r, y: r),
         CGPoint(x: offset + r, y: -r), CGPoint(x: offset - r, y: -r)]
    }
    let initial = pinch.update(square(0.3), opening: true)
    let swipe = pinch.update(square(0.3, offset: 0.1), opening: true)
    let trigger = pinch.update(square(0.15), opening: true)
    let repeatTrigger = pinch.update(square(0.13), opening: true)
    #expect(!initial && !swipe && trigger && !repeatTrigger)
    _ = pinch.update([], opening: false)
    _ = pinch.update(square(0.15), opening: false)
    let spread = pinch.update(square(0.28), opening: false)
    #expect(spread)
}
