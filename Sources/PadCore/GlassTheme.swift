import Foundation

/// Visual preferences are separate from the icon layout and its backups.
package struct GlassTheme: Equatable {
    package enum Style: String, CaseIterable { case regular, clear, classic }
    package enum Tint: String, CaseIterable { case neutral, accent, blue, mint, violet, rose, amber }
    package enum Part: String, CaseIterable { case search, folders, pages }

    package var style: Style
    package var tint: Tint
    package var depth: Int
    package var roundness: Int
    package var parts: Set<Part>

    package init(_ values: [String: Any] = [:]) {
        style = Style(rawValue: values["style"] as? String ?? "") ?? .regular
        tint = Tint(rawValue: values["tint"] as? String ?? "") ?? .neutral
        depth = min(100, max(0, values["depth"] as? Int ?? 32))
        roundness = min(100, max(0, values["roundness"] as? Int ?? 82))
        if let keys = values["parts"] as? [String] {
            parts = Set(keys.compactMap(Part.init(rawValue:)))
        } else {
            parts = Set(Part.allCases)
        }
    }

    package var settings: [String: Any] {
        ["style": style.rawValue, "tint": tint.rawValue, "depth": depth,
         "roundness": roundness, "parts": parts.map(\.rawValue).sorted()]
    }

    package func uses(_ part: Part) -> Bool { style != .classic && parts.contains(part) }

    package func radius(for part: Part) -> CGFloat {
        let fraction = CGFloat(roundness) / 100
        switch part {
        case .search: return 5 + 14 * fraction
        case .folders: return 12 + 34 * fraction
        case .pages: return 4 + 11 * fraction
        }
    }
}
