import Foundation

package enum Badge {
    // Limit what is displayed to a number or a dot, including on closed folders.
    package static func display(_ values: [String]) -> String? {
        var count = 0
        var hasStatus = false
        for value in values where !value.isEmpty {
            if let number = Int(value), number >= 0 {
                count = min(1000, count + min(1000, number))
            } else if value == "999+" {
                count = 1000
            } else {
                hasStatus = true
            }
        }
        if count > 999 { return "999+" }
        if count > 0 { return String(count) }
        return hasStatus ? "•" : nil
    }
}
