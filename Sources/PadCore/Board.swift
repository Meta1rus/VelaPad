import Foundation

package struct GridSize: Codable, Equatable {
    package static let columnRange = 1...12
    package static let rowRange = 1...8
    package let columns: Int
    package let rows: Int
    package var capacity: Int { columns * rows }

    package init(columns: Int = 7, rows: Int = 5) {
        self.columns = min(max(columns, 1), Self.columnRange.upperBound)
        self.rows = min(max(rows, 1), Self.rowRange.upperBound)
    }

    package init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        self.init(columns: try data.decode(Int.self, forKey: .columns),
                  rows: try data.decode(Int.self, forKey: .rows))
    }
}

package struct Tile: Codable, Equatable, Identifiable {
    package let id: String
    package var title: String?
    package var children: [String]
    package var isFolder: Bool { title != nil }
    package var appIDs: [String] { isFolder ? children : [id] }

    package init(_ id: String) {
        self.id = id
        children = []
    }

    package init(folder title: String, children: [String], id: String = "folder:" + UUID().uuidString) {
        self.id = id
        self.title = title
        self.children = children
    }
}

package struct HiddenTile: Codable, Equatable {
    package let id: String
    fileprivate let page: Int
    fileprivate let slot: Int
    fileprivate let onlyTile: Bool
    fileprivate let next: String?
    fileprivate let previous: String?
    fileprivate let grid: GridSize?
    fileprivate let folder: String?
    fileprivate let name: String?
    fileprivate let child: Int?
    fileprivate let nextChild: String?
}

package struct Board: Codable, Equatable {
    package static let columns = 7
    package static let rows = 5
    package static let capacity = columns * rows
    package static let gamesID = "folder:games"
    package static let otherID = "folder:other"
    package private(set) var pages: [[Tile]] = []
    // Omit defaults so an existing layout keeps its exact representation.
    private var customGrid: GridSize?
    package var grid: GridSize { customGrid ?? GridSize() }
    package var tiles: [Tile] { pages.flatMap { $0 } }
    package var allIDs: [String] { tiles.flatMap(\.appIDs) }

    package init() {}

    package init(restoring pages: [[Tile]]) {
        self.pages = pages
        reconcile(allIDs)
    }

    /// Only an explicit size change compacts manual page breaks.
    @discardableResult
    package mutating func resize(_ size: GridSize, currentPage: Int) -> Int {
        let current = min(max(0, currentPage), max(0, pages.count - 1))
        guard grid != size else { return current }
        let first = pages.prefix(current).reduce(0) { $0 + $1.count }
        let ordered = tiles
        customGrid = size == GridSize() ? nil : size
        pages = stride(from: 0, to: ordered.count, by: size.capacity).map { start in
            Array(ordered[start..<min(start + size.capacity, ordered.count)])
        }
        return min(first / size.capacity, max(0, pages.count - 1))
    }

    package func position(_ id: String) -> (page: Int, index: Int)? {
        for (page, items) in pages.enumerated() {
            if let index = items.firstIndex(where: { $0.id == id || $0.children.contains(id) }) {
                return (page, index)
            }
        }
        return nil
    }

    package func tile(_ id: String) -> Tile? {
        guard let (p, i) = position(id) else { return nil }
        return pages[p][i]
    }

    // Keep explicit page breaks. Installing an app must not reshuffle earlier pages.
    package mutating func reconcile(_ ids: [String], groups: [String: (id: String, name: String)] = [:]) {
        let installed = Set(ids)
        var seen = Set<String>()
        var folders = Set<String>()
        for page in pages.indices {
            pages[page] = pages[page].compactMap { item in
                var item = item
                if item.isFolder {
                    guard !installed.contains(item.id), folders.insert(item.id).inserted else { return nil }
                    item.children = item.children.filter { installed.contains($0) && seen.insert($0).inserted }
                    return item.children.isEmpty ? nil : item
                }
                guard installed.contains(item.id), seen.insert(item.id).inserted else { return nil }
                return Tile(item.id)
            }
        }
        tidy()
        for id in ids where seen.insert(id).inserted {
            if let group = groups[id] {
                if let (p, i) = position(group.id) {
                    pages[p][i].children.append(id)
                } else {
                    append(Tile(folder: group.name, children: [id], id: group.id))
                }
            } else {
                append(Tile(id))
            }
        }
    }

    /// Restore the link to a named system folder even when recently installed
    /// utilities or games are a minority of that folder's original contents.
    package mutating func linkLegacyFolder(_ group: String, names: [String]) {
        guard group == Self.otherID || group == Self.gamesID else { return }
        func matches(_ item: Tile) -> Bool {
            guard let title = item.title else { return false }
            return names.contains { title.localizedCaseInsensitiveCompare($0) == .orderedSame }
        }
        let candidates = tiles.filter { $0.id.hasPrefix("folder:legacy:") && matches($0) }
        guard candidates.count == 1, let old = candidates.first, let (p, i) = position(old.id) else { return }
        var children = old.children
        if let existing = tile(group) {
            guard existing.id == group, matches(existing) else { return }
            children += existing.children.filter { !old.children.contains($0) }
        }
        pages[p][i] = Tile(folder: old.title!, children: children, id: group)
        // The adopted folder keeps its original position, even on a later page.
        for page in pages.indices {
            for slot in pages[page].indices.reversed() where pages[page][slot].id == group {
                if page != p || slot != i { pages[page].remove(at: slot) }
            }
        }
        tidy()
    }

    private mutating func append(_ tile: Tile) {
        if pages.isEmpty || pages.last!.count >= grid.capacity { pages.append([]) }
        pages[pages.count - 1].append(tile)
    }

    private mutating func tidy() {
        pages.removeAll(where: \.isEmpty)
        var p = 0
        while p < pages.count {
            if pages[p].count > grid.capacity {
                let overflow = Array(pages[p].dropFirst(grid.capacity))
                pages[p].removeLast(overflow.count)
                if p + 1 == pages.count { pages.append([]) }
                pages[p + 1].insert(contentsOf: overflow, at: 0)
            }
            p += 1
        }
    }

    // Empty source pages survive until insertion so destination indices remain valid.
    private mutating func extract(_ id: String) -> Tile? {
        guard let (p, i) = position(id) else { return nil }
        if pages[p][i].id == id { return pages[p].remove(at: i) }
        pages[p][i].children.removeAll { $0 == id }
        if pages[p][i].children.isEmpty { pages[p].remove(at: i) }
        return Tile(id)
    }

    // Save neighbors so an app can return to its original position after a resize.
    package mutating func hide(_ id: String) -> HiddenTile? {
        guard let (page, slot) = position(id) else { return nil }
        let tile = pages[page][slot]
        guard !tile.isFolder || tile.id != id else { return nil }
        let child = tile.children.firstIndex(of: id)
        let previous = slot > 0 ? pages[page][slot - 1].id : (page > 0 ? pages[page - 1].last?.id : nil)
        let place = HiddenTile(id: id, page: page, slot: slot, onlyTile: pages[page].count == 1,
                               next: pages[page].dropFirst(slot + 1).first?.id, previous: previous, grid: grid,
                               folder: tile.isFolder ? tile.id : nil, name: tile.title,
                               child: child, nextChild: child.flatMap { tile.children.dropFirst($0 + 1).first })
        guard extract(id) != nil else { return nil }
        tidy()
        return place
    }

    package mutating func reveal(_ place: HiddenTile) {
        guard position(place.id) == nil else { return }
        var item = Tile(place.id)
        if let folder = place.folder, let name = place.name {
            if let (p, i) = position(folder), pages[p][i].isFolder {
                let members = pages[p][i].children
                let next = place.nextChild.flatMap { members.firstIndex(of: $0) }
                let index = min(members.count, max(0, next ?? place.child ?? members.count))
                pages[p][i].children.insert(place.id, at: index)
                return
            }
            if position(folder) == nil { item = Tile(folder: name, children: [place.id], id: folder) }
        }
        if let next = place.next, let (p, i) = position(next) {
            pages[p].insert(item, at: i)
        } else if let old = place.grid, old != grid,
                  let previous = place.previous, let (p, i) = position(previous) {
            // After resizing, an old page index can land in the middle of
            // already restored icons. Follow the previous icon across pages.
            pages[p].insert(item, at: i + 1)
        } else if place.onlyTile || place.page >= pages.count || pages.isEmpty {
            pages.insert([item], at: max(0, min(pages.count, place.page)))
        } else {
            let p = max(0, place.page)
            let slot = min(pages[p].count, max(0, place.slot))
            pages[p].insert(item, at: slot)
        }
        tidy()
    }

    // 'slot' is a gap in the page before extraction, including the gap after the last tile.
    package mutating func move(_ id: String, page: Int, slot: Int) {
        guard (0...pages.count).contains(page), let (p, i) = position(id) else { return }
        let count = pages[p].count
        guard let item = extract(id) else { return }
        if page == pages.count { pages.append([]) }
        let shift = p == page && i < slot && pages[p].count < count
        let destination = min(pages[page].count, max(0, slot - (shift ? 1 : 0)))
        pages[page].insert(item, at: destination)
        tidy()
    }

    @discardableResult
    package mutating func group(_ id: String, onto target: String, title: String) -> String? {
        guard id != target, let source = tile(id), source.id != id || !source.isFolder,
              let dest = tile(target), dest.id == target, !dest.children.contains(id),
              extract(id) != nil, let (p, i) = position(target) else { return nil }
        if dest.isFolder {
            pages[p][i].children.append(id)
        } else {
            pages[p][i] = Tile(folder: title, children: [target, id])
        }
        let result = pages[p][i].id
        tidy()
        return result
    }

    package mutating func reorder(_ id: String, inFolder folder: String, slot: Int) {
        guard let (p, i) = position(folder), pages[p][i].id == folder,
              let old = pages[p][i].children.firstIndex(of: id) else { return }
        var members = pages[p][i].children
        members.remove(at: old)
        members.insert(id, at: min(members.count, max(0, slot - (old < slot ? 1 : 0))))
        pages[p][i].children = members
    }

    // Drop into a folder that opened under the pointer. Extract only after
    // validating the destination, since the source page may disappear.
    package mutating func place(_ id: String, inFolder folder: String, slot: Int) {
        guard let dest = tile(folder), dest.id == folder, dest.isFolder else { return }
        if !dest.children.contains(id) {
            guard group(id, onto: folder, title: "") == folder else { return }
        }
        reorder(id, inFolder: folder, slot: slot)
    }

    package mutating func rename(_ folder: String, to title: String) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let (p, i) = position(folder), pages[p][i].id == folder,
              pages[p][i].isFolder else { return }
        pages[p][i].title = String(name.prefix(80))
    }

    package mutating func dissolve(_ folder: String) {
        guard let (p, i) = position(folder), pages[p][i].id == folder,
              pages[p][i].isFolder else { return }
        let children = pages[p].remove(at: i).children.map(Tile.init)
        pages[p].insert(contentsOf: children, at: i)
        tidy()
    }
}
