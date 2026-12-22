import Foundation

package struct IndexEntry {
    package let id: String
    private let names: [String]
    private let initials: String

    package init(id: String, name: String, aliases: [String] = []) {
        self.id = id
        names = ([name] + aliases).map(Self.fold)
        initials = names[0].split(separator: " ").compactMap(\.first).map(String.init).joined()
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
    }

    package static func matches(_ query: String, in entries: [IndexEntry]) -> [String] {
        let term = fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !term.isEmpty else { return entries.map(\.id) }
        var buckets = Array(repeating: [String](), count: 5)
        for entry in entries {
            if entry.names.contains(term) { buckets[0].append(entry.id) }
            else if entry.names.contains(where: { $0.hasPrefix(term) }) { buckets[1].append(entry.id) }
            else if entry.names.contains(where: { $0.contains(" " + term) }) { buckets[2].append(entry.id) }
            else if entry.initials.hasPrefix(term) { buckets[3].append(entry.id) }
            else if entry.names.contains(where: { $0.contains(term) }) { buckets[4].append(entry.id) }
        }
        return buckets.flatMap { $0 }
    }
}
