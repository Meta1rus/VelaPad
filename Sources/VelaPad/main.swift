import Foundation
import PadCore

let apps = Catalog.scan()
var board = Board()
Catalog.update(&board, using: apps)
precondition(!apps.isEmpty && Set(board.allIDs) == Set(apps.map(\.id)))
print("VelaPad · \(apps.count) apps · \(board.pages.count) pages")
