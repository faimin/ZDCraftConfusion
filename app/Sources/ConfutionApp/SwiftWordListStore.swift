import Foundation

/// SwiftObfuscatorManager _init_default_word_lists @0x100c90288 and
/// _load_word_lists @0x100c92908: missing-file defaults, then nonempty stripped
/// lines. Keep case, order and duplicates because they affect random draws.
enum SwiftWordListStore {
    private static var lists: [(String, WritableKeyPath<SwiftNamingRules.WordLists, [String]>)] { [
        ("ios_suffixes", \.iosSuffixes), ("business_domains", \.businessDomains),
        ("nouns", \.nouns), ("verbs", \.verbs), ("adjectives", \.adjectives),
        ("tech_terms", \.techTerms), ("animals", \.animals), ("colors", \.colors)
    ] }

    static func prepareAndLoad(directory: URL) throws -> SwiftNamingRules.WordLists {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var result = SwiftNamingRules.WordLists.builtIn
        for (name, key) in lists {
            let file = directory.appendingPathComponent(name + ".txt")
            if !FileManager.default.fileExists(atPath: file.path) {
                let defaults = SwiftNamingRules.WordLists.builtIn[keyPath: key].joined(separator: "\n")
                try Data(defaults.utf8).write(to: file, options: .withoutOverwriting)
            }
            let content = try String(contentsOf: file, encoding: .utf8)
            result[keyPath: key] = content.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        return result
    }
}
