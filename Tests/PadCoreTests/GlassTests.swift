import Foundation
import Testing
@testable import PadCore

@Test func glassPreferencesRoundTripAndRespectEachSurface() throws {
    for style in GlassTheme.Style.allCases {
        for tint in GlassTheme.Tint.allCases {
            var value = GlassTheme()
            value.style = style
            value.tint = tint
            value.parts = [.search, .pages]
            value.depth = 84
            value.roundness = 17
            let data = try PropertyListSerialization.data(fromPropertyList: value.settings, format: .binary, options: 0)
            let object = try PropertyListSerialization.propertyList(from: data, format: nil)
            let stored = GlassTheme(try #require(object as? [String: Any]))
            #expect(stored == value)
            #expect(stored.uses(.search) == (style != .classic))
            #expect(!stored.uses(.folders))
            #expect(stored.uses(.pages) == (style != .classic))
        }
    }
}

@Test func glassPreferencesClampInvalidNumbersAndKeepTheOffChoice() {
    let value = GlassTheme(["depth": -100, "roundness": 170, "style": "invalid", "tint": "unknown"])
    #expect(value.depth == 0 && value.roundness == 100)
    #expect(value.tint == .neutral && value.style == .regular)
    #expect(value.radius(for: .search) == 19 && value.radius(for: .pages) == 15)
    #expect(GlassTheme.Part.allCases.allSatisfy(value.uses))
    var off = GlassTheme()
    off.parts = []
    #expect(GlassTheme(off.settings).parts.isEmpty)
}
