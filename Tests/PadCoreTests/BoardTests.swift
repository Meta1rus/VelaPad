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

@Test func placeIntoOpenFolderAcrossPages() throws {
    var board = Board()
    board.reconcile(ids)
    let a = board.group("0", onto: "1", title: "Work")
    let b = board.group("75", onto: "76", title: "Study")
    let first = try #require(a)
    let second = try #require(b)
    for i in 2..<15 { board.group(String(i), onto: first, title: "") }
    board.place("75", inFolder: first, slot: 15)
    #expect(board.tile(first)?.children.last == "75")
    board.place("76", inFolder: first, slot: 1)
    #expect(board.tile(second) == nil)
    #expect(board.tile(first)?.children[1] == "76")
    board.place("75", inFolder: first, slot: 0)
    #expect(board.tile(first)?.children.first == "75")
    let valid = board
    board.place(first, inFolder: first, slot: 2)
    board.place("16", inFolder: "17", slot: 0)
    board.place("16", inFolder: "75", slot: 0)
    #expect(board == valid)
    #expect(board.allIDs.sorted() == ids.sorted())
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

@Test func preserveAllAppsUnderRepeatedMoves() throws {
    var board = Board()
    board.reconcile(ids)
    for n in 0..<650 {
        let source = ids[(n * 17 + 3) % ids.count]
        let target = ids[(n * 43 + 20) % ids.count]
        switch n % 6 {
        case 0, 3:
            _ = board.group(source, onto: target, title: "Test")
        case 1:
            let item = try #require(board.tile(source))
            board.move(item.id, page: (n * 7) % (1 + board.pages.count), slot: n % 36)
        case 2:
            board.move(source, page: n % board.pages.count, slot: (n * 5) % 36)
        case 4:
            if let folder = board.tiles.last(where: { $0.isFolder }) {
                board.dissolve(folder.id)
            }
        default:
            let before = board
            board.reconcile(ids)
            #expect(board == before)
        }
        #expect(board.allIDs.count == ids.count)
        #expect(Set(board.allIDs) == Set(ids))
        #expect(board.pages.allSatisfy { (1...35).contains($0.count) })
        #expect(board.tiles.allSatisfy { !$0.isFolder || !$0.children.isEmpty })
    }
}

@Test func recoverMalformedLayoutAndRejectInvalidMoves() throws {
    let bad = #"{"pages":[[{"id":"a","children":[]},{"id":"a","children":[]},{"id":"lost","children":[]}],[]]}"#
    var board = try JSONDecoder().decode(Board.self, from: Data(bad.utf8))
    board.reconcile(["a", "b", "b"])
    #expect(board.pages.map(\.count) == [2])
    let valid = board
    board.move("a", page: -1, slot: 2)
    board.move("b", page: 5, slot: 3)
    _ = board.group("b", onto: "b", title: "Duplicate")
    _ = board.group("a", onto: "missing", title: "Missing")
    #expect(board == valid)
}

@Test func badgesLimitStatusAndSumFolderCounts() {
    #expect(Badge.display([]) == nil)
    #expect(Badge.display(["0"]) == nil)
    #expect(Badge.display(["3", "7"]) == "10")
    #expect(Badge.display(["unread"]) == "•")
    #expect(Badge.display([String(Int.max), "12"]) == "999+")
}
