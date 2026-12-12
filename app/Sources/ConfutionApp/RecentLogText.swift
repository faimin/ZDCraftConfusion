import Foundation

/// A display budget, deliberately separate from the model's full source response.
enum RecentLogText {
    static let maximumBytes = 262144
    static let maximumEntryBytes = 8192
    static let maximumEntries = 1000

    static func tail(_ text: String, limit: Int = maximumBytes) -> String {
        guard text.utf8.count > limit else { return text }
        var bytes = text.utf8.suffix(max(0, limit))
        // A byte budget must never introduce a broken UTF-8 scalar.
        while let first = bytes.first, (first & 0xC0) == 0x80 { bytes = bytes.dropFirst() }
        return String(decoding: bytes, as: UTF8.self)
    }
}
