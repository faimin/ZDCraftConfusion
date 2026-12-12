import Foundation

enum SwiftRenameRules {
    static func uniqueGeneratedName(reserved: Set<String>, generate: () -> String) -> String {
        var candidate = ""
        for _ in 0..<32 {
            candidate = generate()
            if !reserved.contains(candidate) { return candidate }
        }
        // Finite naming vocabularies can be exhausted. Preserve the generated
        // style and choose a deterministic free suffix instead of looping.
        var suffix = 1
        while reserved.contains(candidate + String(suffix)) { suffix += 1 }
        return candidate + String(suffix)
    }

    /// replace_in_files sorts mappings by scalar length; the per-file helper
    /// at 0x100cb6550 preserves import lines and replaces whole names elsewhere.
    static func replaceClassNames(in text: String, mapping: [String: String]) -> String {
        let ordered = mapping.sorted { $0.key.unicodeScalars.count > $1.key.unicodeScalars.count }
        let patterns = ordered.compactMap { original, replacement -> (NSRegularExpression, String)? in
            guard !original.isEmpty,
                  let regex = try? NSRegularExpression(pattern: #"\b"# + NSRegularExpression.escapedPattern(for: original) + #"\b"#)
            else { return nil }
            return (regex, replacement)
        }
        let importPattern = try! NSRegularExpression(pattern: #"^\s*(#import|import|@import)\s+"#)
        return text.components(separatedBy: "\n").map { line in
            guard importPattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) == nil else { return line }
            return patterns.reduce(line) { current, entry in
                var result = current
                for match in entry.0.matches(in: current, range: NSRange(current.startIndex..., in: current)).reversed() {
                    if let range = Range(match.range, in: result) {
                        result.replaceSubrange(range, with: entry.1)
                    }
                }
                return result
            }
        }.joined(separator: "\n")
    }

    /// SourceKitten tree traversal at 0x100ca8088. Python counts Unicode
    /// code points and isupper() requires at least one cased character.
    static func classNames(in structure: Any, minLength: Int) -> [String] {
        if let nodes = structure as? [Any] {
            return nodes.flatMap { classNames(in: $0, minLength: minLength) }
        }
        guard let node = structure as? [String: Any] else { return [] }
        var names: [String] = []
        if let kind = node["key.kind"] as? String,
           kind.contains("source.lang.swift.decl.class") || kind.contains("source.lang.swift.decl.struct"),
           let name = node["key.name"] as? String,
           !name.isEmpty, name.unicodeScalars.count >= minLength, !isUppercase(name) {
            names.append(name)
        }
        if let children = node["key.substructure"] {
            names += classNames(in: children, minLength: minLength)
        }
        return names
    }

    private static func isUppercase(_ name: String) -> Bool {
        let cased = name.unicodeScalars.filter { $0.properties.isCased }
        return !cased.isEmpty && cased.allSatisfy { $0.properties.isUppercase }
    }

    /// _is_system_class at 0x100cab610: a prefix alone is insufficient.
    /// Prefixes longer than two characters return true immediately; shorter
    /// prefixes require an uppercase remainder and a system type word.
    static func isSystemClass(_ name: String) -> Bool {
        if systemNames.contains(name) { return true }
        let scalars = Array(name.unicodeScalars)
        return ConfutionConstants.systemClassPrefixes.contains { prefix in
            let prefixLength = prefix.unicodeScalars.count
            guard name.hasPrefix(prefix) else { return false }
            if prefixLength > 2 { return true }
            guard scalars.count > prefixLength,
                  scalars[prefixLength].properties.isUppercase else { return false }
            return systemTypeWords.contains { name.contains($0) }
        }
    }

    private static let systemNames: Set<String> = [
        "State", "SDWebImage", "Scene", "Set", "StateObject", "AFNetworking", "Published",
        "EnvironmentObject", "Moya", "Identifiable", "Int", "SVProgressHUD", "Realm", "Optional",
        "FMDB", "MBProgressHUD", "Kingfisher", "Comparable", "Array", "Alamofire", "Firebase",
        "ObservedObject", "SQLite", "Hashable", "SnapKit", "FetchRequest", "Equatable", "Double",
        "View", "Float", "String", "AppStorage", "App", "Dictionary", "Error", "Bool", "RxSwift",
        "Crashlytics", "RxCocoa", "Environment", "ObservableObject", "Binding", "Result", "Codable"
    ]
    private static let systemTypeWords = [
        "View", "Controller", "Cell", "Button", "Label", "Image", "TextField", "TextView", "ScrollView",
        "TableView", "CollectionView", "NavigationController", "TabBarController", "Alert", "Action",
        "Gesture", "Recognizer", "Animator", "Transition", "Presentation"
    ]
}

enum MethodRenameRules {
    /// Property/IB regexes from 0x100c40dac, 0x100c42c54, 0x100c48ee8,
    /// 0x100c4a2f8; accessor pairing at 0x101c6f610. Analyze the whole project
    /// together so declarations in headers can pair with implementation files.
    static func protectedMethods(in sources: [(text: String, filePath: String)]) -> Set<String> {
        var protected = Set<String>()
        var allMethods = Set<String>()
        for source in sources {
            if [".m", ".h", ".mm"].contains(where: source.filePath.hasSuffix) {
                let properties = captures(#"@property\b[^;]*?\b([A-Za-z_][A-Za-z0-9_]*)\s*;"#, in: source.text)
                for name in properties {
                    protected.insert(name)
                    protected.insert(setterName(for: name))
                }
                protected.formUnion(captures(#"@property\b[^;]*?\bgetter\s*=\s*([A-Za-z_][A-Za-z0-9_]*)"#, in: source.text))
                protected.formUnion(captures(#"@property\b[^;]*?\bsetter\s*=\s*([A-Za-z_][A-Za-z0-9_]*)"#, in: source.text))
                allMethods.formUnion(captures(#"[-+]\s*\([^)]+\)\s*([A-Za-z_][A-Za-z0-9_]*(?::[A-Za-z_][A-Za-z0-9_]*)*:?)"#, in: source.text))
                if !source.filePath.hasSuffix(".mm") {
                    protected.formUnion(captures(#"\bIBOutlet\b[^;]*?\b([A-Za-z_][A-Za-z0-9_]*)\s*;"#, in: source.text))
                    protected.formUnion(captures(#"\(IBAction\)\s*([A-Za-z_][A-Za-z0-9_]*)\s*:"#, in: source.text))
                }
            } else if source.filePath.hasSuffix(".swift") {
                let lineComments = removing(#"//.*?$"#, in: source.text, options: .anchorsMatchLines)
                let uncommented = removing(#"/\*.*?\*/"#, in: lineComments, options: .dotMatchesLineSeparators)
                protected.formUnion(captures(#"(?:var|let)\s+([A-Za-z_][A-Za-z0-9_]*)\s*:"#, in: uncommented))
                protected.formUnion(captures(#"@IBOutlet\s+.*?\s+var\s+([A-Za-z_][A-Za-z0-9_]*)\s*:"#, in: source.text))
                protected.formUnion(captures(#"@IBAction\s+func\s+([A-Za-z_][A-Za-z0-9_]*)\s*\("#, in: source.text))
            }
        }
        for getter in allMethods where !getter.contains(":") {
            let setter = setterName(for: getter)
            if allMethods.contains(setter + ":") {
                protected.insert(getter)
                // The original accessor set keeps the selector's colon. The
                // scanner UI stores its first component without the colon.
                protected.insert(setter + ":")
                protected.insert(setter)
            }
        }
        return protected
    }

    private static func setterName(for name: String) -> String {
        guard let first = name.unicodeScalars.first else { return "set" }
        return "set" + String(first).uppercased() + String(String.UnicodeScalarView(name.unicodeScalars.dropFirst()))
    }

    private static func captures(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    private static func removing(_ pattern: String, in text: String, options: NSRegularExpression.Options) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
    }

    /// Context patterns decoded from _safe_replace_method at 0x100c5ac30.
    /// These are text regexes: code-looking text inside comments can match,
    /// as in the original; this is not a syntax-aware source transformation.
    static func safeReplace(in text: String, original: String, replacement: String, filePath: String) -> String {
        guard !original.isEmpty, text.contains(original) else { return text }
        let patterns: [(String, String, Bool)]
        if [".m", ".h", ".mm"].contains(where: filePath.hasSuffix) {
            patterns = [
                (#"([-+]\s*\([^)]+\)\s*)\b"#, #"\b(?=\s*[:;{\]])"#, true),
                (#"(\[(?:[^\[\]]|\[[^\]]*\])*\s+)\b"#, #"\b(?=\s*[:;\]])"#, true),
                (#"(\b\w+\s*\.\s*)\b"#, #"\b(?!\s*:)"#, true),
                (#"(@selector\s*\(\s*)\b"#, #"\b(?=\s*[:)])"#, true),
                (#"(NSSelectorFromString\s*\(\s*@")\b"#, #"\b"#, true)
            ]
        } else if filePath.hasSuffix(".swift") {
            patterns = [
                (#"(func\s+)\b"#, #"\b(?=\s*[\(_:])"#, true),
                (#"(\.\s*)\b"#, #"\b(?=\s*[\(_:{])"#, true),
                (#"(?<!func\s)(?<!\.)(?<!\w)\b"#, #"\b(?=\s*[({])"#, false),
                (#"(#selector\s*\((?:[^.()]+\.)?)\b"#, #"\b"#, true)
            ]
        } else {
            return text
        }
        var result = text
        let escapedName = NSRegularExpression.escapedPattern(for: original)
        for (before, after, preservePrefix) in patterns {
            guard let regex = try? NSRegularExpression(pattern: before + escapedName + after) else { continue }
            let input = result
            let matches = regex.matches(in: input, range: NSRange(input.startIndex..., in: input))
            for match in matches.reversed() {
                guard let range = Range(match.range, in: result) else { continue }
                let prefix: String
                if preservePrefix, let prefixRange = Range(match.range(at: 1), in: input) {
                    prefix = String(input[prefixRange])
                } else {
                    prefix = ""
                }
                result.replaceSubrange(range, with: prefix + replacement)
            }
        }
        return result
    }
}
