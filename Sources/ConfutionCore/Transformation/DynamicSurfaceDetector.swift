import Foundation

/// Lexical over-approximation of names reachable by the Objective-C runtime,
/// Interface Builder or external modules. Missing a name weakens the AI guard;
/// an extra name only causes more refusals. Not dynamic-reference analysis.
enum DynamicSurfaceDetector {
    enum Language { case swift, objectiveC }

    struct Token: Equatable {
        enum Kind: Equatable { case identifier, punctuation, string }
        let kind: Kind
        /// Strings always carry the sentinel `"` so their content never matches punctuation.
        let text: String
        var content = ""
        var lineStart = false
    }

    static func language(for relativePath: String) -> Language? {
        switch URL(fileURLWithPath: relativePath).pathExtension.lowercased() {
        case "swift": .swift
        case "h", "m", "mm": .objectiveC
        default: nil
        }
    }

    static func detect(in source: String, relativePath: String) -> [String] {
        guard let language = language(for: relativePath) else { return [] }
        let tokens = lex(Array(source.unicodeScalars), language: language)
        let names = language == .swift ? swiftNames(tokens) : objectiveCNames(tokens)
        return Set(names.filter(isName)).sorted()
    }

    // MARK: Lexer

    static func isIdentifierScalar(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "_" || scalar == "$" || CharacterSet.alphanumerics.contains(scalar)
    }

    private static func lex(_ s: [Unicode.Scalar], language: Language) -> [Token] {
        var tokens: [Token] = []
        var i = 0
        var lineStart = true
        func at(_ offset: Int) -> Unicode.Scalar? { i + offset < s.count ? s[i + offset] : nil }
        func push(_ kind: Token.Kind, _ text: String) {
            tokens.append(kind == .string ? .init(kind: .string, text: "\"", content: text, lineStart: lineStart)
                                          : .init(kind: kind, text: text, lineStart: lineStart))
            lineStart = false
        }
        while i < s.count {
            let c = s[i]
            if c == "\n" { lineStart = true; i += 1; continue }
            if c == " " || c == "\t" || c == "\r" { i += 1; continue }
            if c == "/", at(1) == "/" {
                while i < s.count, s[i] != "\n" { i += 1 }
                continue
            }
            if c == "/", at(1) == "*" {
                i += 2
                var depth = 1
                while i < s.count, depth > 0 {
                    if language == .swift, s[i] == "/", at(1) == "*" { depth += 1; i += 2 }
                    else if s[i] == "*", at(1) == "/" { depth -= 1; i += 2 }
                    else { i += 1 }
                }
                continue
            }
            if language == .swift, c == "#" || c == "\"" {
                var hashes = 0
                while at(hashes) == "#" { hashes += 1 }
                if at(hashes) == "\"" {
                    i += hashes
                    push(.string, swiftString(s, &i, hashes: hashes))
                    continue
                }
            }
            if language == .objectiveC, c == "\"" || c == "'" {
                push(.string, cString(s, &i, quote: c))
                continue
            }
            if isIdentifierScalar(c) {
                var text = String.UnicodeScalarView()
                while i < s.count, isIdentifierScalar(s[i]) { text.append(s[i]); i += 1 }
                push(.identifier, String(text))
                continue
            }
            push(.punctuation, String(c))
            i += 1
        }
        return tokens
    }

    /// `i` points at the opening quote; returns content with interpolations removed.
    private static func swiftString(_ s: [Unicode.Scalar], _ i: inout Int, hashes: Int) -> String {
        let multiline = i + 2 < s.count && s[i + 1] == "\"" && s[i + 2] == "\""
        i += multiline ? 3 : 1
        var content = String.UnicodeScalarView()
        func closes(at index: Int) -> Bool {
            let quotes = multiline ? 3 : 1
            guard index + quotes + hashes <= s.count else { return false }
            for k in 0..<quotes where s[index + k] != "\"" { return false }
            for k in 0..<hashes where s[index + quotes + k] != "#" { return false }
            return true
        }
        while i < s.count {
            if closes(at: i) { i += (multiline ? 3 : 1) + hashes; return String(content) }
            if s[i] == "\n", !multiline { return String(content) }
            if s[i] == "\\" {
                var k = 1
                while k <= hashes, i + k < s.count, s[i + k] == "#" { k += 1 }
                if k == hashes + 1 {
                    i += k
                    if i < s.count, s[i] == "(" { skipInterpolation(s, &i) } else { i += 1 }
                    continue
                }
            }
            content.append(s[i])
            i += 1
        }
        return String(content)
    }

    /// `i` points at `(`; skips balanced parentheses and simple nested strings.
    private static func skipInterpolation(_ s: [Unicode.Scalar], _ i: inout Int) {
        var depth = 0
        var inString = false
        while i < s.count {
            let c = s[i]
            if inString {
                if c == "\\" { i += 2; continue }
                if c == "\"" { inString = false }
            } else if c == "\"" { inString = true }
            else if c == "(" { depth += 1 }
            else if c == ")" { depth -= 1; if depth == 0 { i += 1; return } }
            else if c == "\n" { return }
            i += 1
        }
    }

    private static func cString(_ s: [Unicode.Scalar], _ i: inout Int, quote: Unicode.Scalar) -> String {
        i += 1
        var content = String.UnicodeScalarView()
        while i < s.count, s[i] != quote, s[i] != "\n" {
            if s[i] == "\\" { i += 1 }
            if i < s.count { content.append(s[i]); i += 1 }
        }
        if i < s.count, s[i] == quote { i += 1 }
        return String(content)
    }

    // MARK: Swift

    private static let swiftAttributeMarkers: Set<String> = ["objc", "IBAction", "IBOutlet", "IBInspectable", "IBDesignable",
                                                             "NSManaged", "GKInspectable", "objcMembers"]
    private static let swiftModifierMarkers: Set<String> = ["dynamic", "public", "open", "override"]
    private static let swiftModifiers: Set<String> = ["final", "static", "override", "public", "open", "internal", "fileprivate",
        "private", "package", "dynamic", "required", "convenience", "lazy", "weak", "unowned", "mutating", "nonmutating",
        "optional", "indirect", "nonisolated", "isolated", "distributed", "prefix", "postfix", "infix", "consuming", "borrowing"]
    private static let swiftDeclarations: Set<String> = ["func", "var", "let", "class", "struct", "enum", "protocol",
        "typealias", "actor", "extension", "associatedtype", "case", "init", "deinit", "subscript", "macro"]
    private static let swiftTypeDeclarations: Set<String> = ["class", "struct", "enum", "protocol", "actor", "extension"]
    private static let stringLookups: Set<String> = ["Selector", "NSSelectorFromString", "NSClassFromString", "NSProtocolFromString"]
    private static let excluded: Set<String> = ["_", "self", "Self", "super", "getter", "setter", "init", "nil", "true", "false"]

    private struct Declaration {
        let keyword: String
        let keywordIndex: Int
        let name: String?
    }

    /// From `start`, skips modifiers/attributes to a declaration keyword.
    private static func declaration(_ t: [Token], from start: Int) -> Declaration? {
        var j = start
        var steps = 0
        while j < t.count, steps < 64 {
            steps += 1
            let token = t[j]
            if token.kind == .punctuation, token.text == "@", j + 1 < t.count, t[j + 1].kind == .identifier {
                j += 2
                if j < t.count, t[j].text == "(" { j = skipBalanced(t, from: j) }
                continue
            }
            guard token.kind == .identifier else { return nil }
            if token.text == "class", j + 1 < t.count, t[j + 1].kind == .identifier,
               swiftDeclarations.contains(t[j + 1].text) || swiftModifiers.contains(t[j + 1].text) {
                j += 1; continue
            }
            if swiftDeclarations.contains(token.text) {
                let name = j + 1 < t.count && t[j + 1].kind == .identifier ? t[j + 1].text : nil
                return .init(keyword: token.text, keywordIndex: j, name: ["init", "deinit", "subscript"].contains(token.text) ? nil : name)
            }
            guard swiftModifiers.contains(token.text) else { return nil }
            j += 1
            if j < t.count, t[j].text == "(" { j = skipBalanced(t, from: j) }
        }
        return nil
    }

    private static func swiftNames(_ t: [Token]) -> [String] {
        var names: [String] = []
        var i = 0
        while i < t.count {
            let token = t[i]
            let previousIsDot = i > 0 && t[i - 1].text == "."
            if token.kind == .punctuation, token.text == "@", i + 1 < t.count, t[i + 1].kind == .identifier,
               swiftAttributeMarkers.contains(t[i + 1].text) {
                let attribute = t[i + 1].text
                var next = i + 2
                if next < t.count, t[next].text == "(" {
                    let end = skipBalanced(t, from: next)
                    names += identifiers(t, in: next + 1..<max(next + 1, end - 1))
                    next = end
                }
                if let decl = declaration(t, from: next) {
                    if let name = decl.name { names.append(name) }
                    if swiftTypeDeclarations.contains(decl.keyword),
                       attribute == "objcMembers" || (attribute == "objc" && ["extension", "protocol"].contains(decl.keyword)) {
                        names += bodyMembers(t, after: decl.keywordIndex, casesOnly: false)
                    }
                    names += caseNames(t, decl: decl)
                }
                i += 2
                continue
            }
            if token.kind == .identifier, !previousIsDot, swiftModifierMarkers.contains(token.text),
               let decl = declaration(t, from: i + 1) {
                if let name = decl.name { names.append(name) }
                if token.text == "public" || token.text == "open" {
                    if decl.keyword == "enum" { names += bodyMembers(t, after: decl.keywordIndex, casesOnly: true) }
                    if decl.keyword == "protocol" { names += bodyMembers(t, after: decl.keywordIndex, casesOnly: false) }
                }
                names += caseNames(t, decl: decl)
                i += 1
                continue
            }
            if token.text == "#", i + 2 < t.count, ["selector", "keyPath"].contains(t[i + 1].text), t[i + 2].text == "(" {
                let end = skipBalanced(t, from: i + 2)
                names += identifiers(t, in: i + 3..<max(i + 3, end - 1))
                i = end
                continue
            }
            names += stringLookup(t, at: i)
            i += 1
        }
        return names
    }

    /// `public case a, b` style lists directly after a marker.
    private static func caseNames(_ t: [Token], decl: Declaration) -> [String] {
        decl.keyword == "case" ? Array(caseList(t, from: decl.keywordIndex + 1).dropFirst()) : []
    }

    private static func caseList(_ t: [Token], from start: Int) -> [String] {
        var names: [String] = []
        var j = start
        while j < t.count, t[j].kind == .identifier {
            names.append(t[j].text)
            j += 1
            if j < t.count, t[j].text == "(" { j = skipBalanced(t, from: j) }
            if j < t.count, t[j].text == "=" { j += 2 }
            guard j < t.count, t[j].text == ",", !t[j].lineStart else { break }
            j += 1
        }
        return names
    }

    /// Direct (depth-1) member names of the type body following a type keyword.
    private static func bodyMembers(_ t: [Token], after keywordIndex: Int, casesOnly: Bool) -> [String] {
        var j = keywordIndex + 1
        while j < t.count, t[j].text != "{" {
            if t[j].text == ";" || t[j].text == "}" { return [] }
            j += 1
        }
        guard j < t.count else { return [] }
        let end = skipBalanced(t, from: j, open: "{", close: "}")
        var names: [String] = []
        var depth = 0
        var k = j
        while k < end {
            let token = t[k]
            if token.text == "{" { depth += 1 } else if token.text == "}" { depth -= 1 }
            else if depth == 1, token.kind == .identifier, k == 0 || t[k - 1].text != "." {
                if token.text == "case" {
                    names += caseList(t, from: k + 1)
                } else if !casesOnly, swiftDeclarations.contains(token.text),
                          !["init", "deinit", "subscript", "case"].contains(token.text),
                          k + 1 < end, t[k + 1].kind == .identifier,
                          !(token.text == "class" && (swiftDeclarations.contains(t[k + 1].text) || swiftModifiers.contains(t[k + 1].text))) {
                    names.append(t[k + 1].text)
                }
            }
            k += 1
        }
        return names
    }

    // MARK: Objective-C

    private static func objectiveCNames(_ t: [Token]) -> [String] {
        var names: [String] = []
        var i = 0
        while i < t.count {
            let token = t[i]
            if token.text == "@", i + 1 < t.count, t[i + 1].kind == .identifier {
                let keyword = t[i + 1].text
                var j = i + 2
                switch keyword {
                case "interface", "implementation", "protocol":
                    if j < t.count, t[j].text == "(" {
                        let end = skipBalanced(t, from: j)
                        names += identifiers(t, in: j + 1..<max(j + 1, end - 1))
                        i = end; continue
                    }
                    if j < t.count, t[j].kind == .identifier {
                        names.append(t[j].text)
                        j += 1
                        if j + 2 < t.count, t[j].text == "(", t[j + 1].kind == .identifier, t[j + 2].text == ")" {
                            names.append(t[j + 1].text)
                        }
                    }
                case "class", "synthesize", "dynamic":
                    while j < t.count, t[j].text != ";" {
                        if t[j].kind == .identifier { names.append(t[j].text) }
                        j += 1
                    }
                case "property":
                    if j < t.count, t[j].text == "(" {
                        let end = skipBalanced(t, from: j)
                        var k = j + 1
                        while k + 2 < end {
                            if ["getter", "setter"].contains(t[k].text), t[k + 1].text == "=", t[k + 2].kind == .identifier {
                                names.append(t[k + 2].text)
                            }
                            k += 1
                        }
                        j = end
                    }
                    var last: String?
                    var block: String?
                    while j < t.count, t[j].text != ";" {
                        if t[j].kind == .identifier { last = t[j].text }
                        if t[j].text == "^", j + 1 < t.count, t[j + 1].kind == .identifier, block == nil { block = t[j + 1].text }
                        j += 1
                    }
                    if let name = block ?? last { names.append(name) }
                    i = j; continue
                case "selector":
                    if j < t.count, t[j].text == "(" {
                        let end = skipBalanced(t, from: j)
                        names += identifiers(t, in: j + 1..<max(j + 1, end - 1))
                        i = end; continue
                    }
                default: break
                }
                i += 2
                continue
            }
            if token.lineStart, token.text == "-" || token.text == "+", i + 1 < t.count, t[i + 1].text == "(" {
                var j = skipBalanced(t, from: i + 1)
                if j < t.count, t[j].kind == .identifier { names.append(t[j].text) }
                while j < t.count, t[j].text != "{", t[j].text != ";" {
                    if t[j].kind == .identifier, j + 1 < t.count, t[j + 1].text == ":" { names.append(t[j].text) }
                    j += 1
                }
                i = j
                continue
            }
            names += stringLookup(t, at: i)
            i += 1
        }
        return names
    }

    // MARK: Shared

    /// `Lookup("name")` / `Lookup(@"name")` string contents split into identifier components.
    private static func stringLookup(_ t: [Token], at i: Int) -> [String] {
        guard t[i].kind == .identifier, stringLookups.contains(t[i].text), i + 2 < t.count, t[i + 1].text == "(" else { return [] }
        var j = i + 2
        if t[j].text == "@" { j += 1 }
        guard j < t.count, t[j].kind == .string else { return [] }
        var parts: [String] = []
        var current = String.UnicodeScalarView()
        guard t[j].text == "\"" else { return [] }
        for scalar in t[j].content.unicodeScalars {
            if isIdentifierScalar(scalar) { current.append(scalar) }
            else if !current.isEmpty { parts.append(String(current)); current.removeAll() }
        }
        if !current.isEmpty { parts.append(String(current)) }
        return parts
    }

    private static func identifiers(_ t: [Token], in range: Range<Int>) -> [String] {
        range.compactMap { t[$0].kind == .identifier ? t[$0].text : nil }
    }

    /// `start` indexes the opening token; returns the index after its match (or end).
    private static func skipBalanced(_ t: [Token], from start: Int, open: String = "(", close: String = ")") -> Int {
        var depth = 0
        var j = start
        while j < t.count {
            if t[j].kind == .punctuation {
                if t[j].text == open { depth += 1 }
                else if t[j].text == close { depth -= 1; if depth == 0 { return j + 1 } }
            }
            j += 1
        }
        return t.count
    }

    private static func isName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, !excluded.contains(name),
              first == "_" || first == "$" || CharacterSet.letters.contains(first) else { return false }
        return true
    }
}
