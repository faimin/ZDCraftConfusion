import Foundation

/// Conservative Objective-C/Objective-C++ insertion rules. This is a lexical
/// safety layer, rather than a replacement for a compiler's syntax tree.
enum InjectionRules {
    static func snippet(settings: CodeInjector.Settings, methodIndex: Int, seed: Int) -> String {
        let level = settings.complexity
        let salt = (UInt(bitPattern: seed) &+ UInt(bitPattern: methodIndex) &* 7) % 997
        let body: String
        switch level {
        case 1:
            body = "    /* cf_\(salt) */ (void)0;"
        case 2:
            body = "    if ((\(salt) * \(salt)) >= 0) { (void)\(salt); } else { (void)0; }"
        case 3:
            body = "    { volatile int cfq_\(salt) = \(salt); for (int cfi_\(salt) = 0; cfi_\(salt) < 1; cfi_\(salt)++) { cfq_\(salt) += cfi_\(salt); } (void)cfq_\(salt); }"
        case 4:
            body = settings.deadCode
                ? "    { volatile int cfm_\(salt) = \(salt) ^ (\(salt) << 1); __sync_synchronize(); if (cfm_\(salt) == (\(salt) ^ (\(salt) << 1))) { (void)cfm_\(salt); } }"
                : "    { volatile int cfm_\(salt) = \(salt); __sync_synchronize(); (void)cfm_\(salt); }"
        default:
            body = "    { volatile long cfx_\(salt) = \(salt); for (long cfi_\(salt) = 0; cfi_\(salt) < 3; cfi_\(salt)++) { cfx_\(salt) = cfx_\(salt) * 33 + \(salt); } (void)cfx_\(salt); }"
        }
        guard settings.flatten && level >= ConfutionConstants.flatteningMinComplexity else { return body }
        return "    { volatile unsigned cfs_\(salt) = 0; switch (cfs_\(salt)) { case 0: {\n\(body)\n    break; } default: { break; } } }"
    }

    /// Returns (new text, injected method count, total complete method count).
    static func inject(into text: String, settings: CodeInjector.Settings, seed: Int) -> (String, Int, Int) {
        let source = Array(text.utf16)
        let lexical = maskedSource(source)
        let masked = String(decoding: lexical.units, as: UTF16.self)
        let pattern = #"(?m)^[ \t]*[-+][ \t]*\([^)\r\n]+\)[ \t]*([A-Za-z_][A-Za-z0-9_]*)[^;{}]*\{"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return (text, 0, 0) }
        struct Method {
            let name: String
            let open: Int
            let close: Int
            let hasDirective: Bool
        }
        var methods: [Method] = []
        for match in regex.matches(in: masked, range: NSRange(location: 0, length: source.count)) {
            if let previous = methods.last, match.range.location <= previous.close { continue }
            let open = NSMaxRange(match.range) - 1
            var depth = 1
            var close = open + 1
            while close < source.count {
                if lexical.units[close] == 123 { depth += 1 }
                if lexical.units[close] == 125 { depth -= 1 }
                if depth == 0 { break }
                close += 1
            }
            guard depth == 0 else { continue }
            methods.append(Method(
                name: (masked as NSString).substring(with: match.range(at: 1)), open: open, close: close,
                hasDirective: lexical.directives.contains { $0 >= open && $0 < close }))
        }
        let filters = settings.filterPatterns.compactMap { pattern -> NSRegularExpression? in
            let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return nil }
            return try? NSRegularExpression(pattern: trimmed)
        }
        let eligible = methods.indices.filter { index in
            let method = methods[index]
            return !method.hasDirective && !filters.contains {
                $0.firstMatch(in: method.name, range: NSRange(location: 0, length: method.name.utf16.count)) != nil
            }
        }
        let ratio = min(max(settings.ratio, 0), 100)
        let wanted = Int((Double(eligible.count) * Double(ratio) / 100).rounded())
        var chosen = Set<Int>()
        if settings.randomized {
            var state = UInt64(bitPattern: Int64(seed &+ 1))
            var attempts = 0
            while chosen.count < wanted && attempts < wanted * 50 + 50 && !eligible.isEmpty {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                chosen.insert(eligible[Int((state >> 33) % UInt64(eligible.count))])
                attempts += 1
            }
        } else {
            chosen = Set(eligible.prefix(wanted))
        }
        var insertions: [(offset: Int, code: String)] = []
        for index in methods.indices where chosen.contains(index) {
            let method = methods[index]
            let boundaries = statementBoundaries(lexical.units, open: method.open, close: method.close)
            let midpoint = (method.open + method.close) / 2
            let middle = boundaries.min { abs($0 - midpoint) < abs($1 - midpoint) } ?? method.open + 1
            let positions: [Int]
            switch settings.position {
            case "方法中间": positions = [middle]
            case "方法结束": positions = [boundaries.last!]
            case "随机位置":
                let salt = UInt(bitPattern: seed) &+ UInt(index) &* 13
                positions = [boundaries[Int(salt % UInt(boundaries.count))]]
            case "多个位置":
                let end = boundaries.last!
                positions = middle == end ? Array(Set([boundaries[0], end])).sorted() : [middle, end]
            default: positions = [method.open + 1]
            }
            for (part, position) in positions.enumerated() {
                let code = snippet(settings: settings, methodIndex: index + part * 100, seed: seed)
                insertions.append((position, "\n" + code + "\n"))
            }
        }
        let output = NSMutableString(string: text)
        for insertion in insertions.sorted(by: { $0.offset > $1.offset }) {
            output.insert(insertion.code, at: insertion.offset)
        }
        return (output as String, chosen.count, methods.count)
    }

    /// Semicolons inside expressions, nested blocks and for-loop headers cannot
    /// end a method-level statement. A following else/catch/while still belongs
    /// to its preceding control statement, so it also cannot be split.
    private static func statementBoundaries(_ units: [UInt16], open: Int, close: Int) -> [Int] {
        var result = [open + 1]
        var braces = 0
        var parentheses = 0
        var brackets = 0
        for index in (open + 1)..<close {
            switch units[index] {
            case 123: braces += 1
            case 125: braces -= 1
            case 40: parentheses += 1
            case 41: parentheses -= 1
            case 91: brackets += 1
            case 93: brackets -= 1
            case 59 where braces == 0 && parentheses == 0 && brackets == 0:
                var next = index + 1
                while next < close && isWhitespace(units[next]) { next += 1 }
                if next < close && units[next] == 64 { next += 1 }
                let start = next
                while next < close && isIdentifier(units[next]) { next += 1 }
                let following = String(decoding: units[start..<next], as: UTF16.self)
                if !["else", "catch", "finally", "while"].contains(following) { result.append(index + 1) }
            default: break
            }
        }
        return result
    }

    private static func isWhitespace(_ unit: UInt16) -> Bool {
        unit == 32 || (9...13).contains(unit)
    }

    private static func isIdentifier(_ unit: UInt16) -> Bool {
        (65...90).contains(unit) || (97...122).contains(unit) || (48...57).contains(unit) || unit == 95
    }

    /// Preserve UTF-16 offsets and newlines while hiding lexical content which
    /// can contain braces or apparent method declarations.
    private static func maskedSource(_ source: [UInt16]) -> (units: [UInt16], directives: [Int]) {
        var result = source
        var directives: [Int] = []
        var index = 0
        func hide(_ range: Range<Int>) {
            for position in range where source[position] != 10 && source[position] != 13 { result[position] = 32 }
        }
        while index < source.count {
            let start = index
            if source[index] == 35 {
                var beginning = index
                while beginning > 0 && source[beginning - 1] != 10 { beginning -= 1 }
                if result[beginning..<index].allSatisfy(isWhitespace) {
                    directives.append(index)
                    repeat {
                        while index < source.count && source[index] != 10 { index += 1 }
                        let continued = index > start && (source[index - 1] == 92 || (source[index - 1] == 13 && index > start + 1 && source[index - 2] == 92))
                        if index < source.count { index += 1 }
                        if !continued { break }
                    } while index < source.count
                    hide(start..<index)
                    continue
                }
            }
            if index + 1 < source.count && source[index] == 47 && source[index + 1] == 47 {
                index += 2
                while index < source.count {
                    if source[index] == 10 {
                        let continued = source[index - 1] == 92 || (source[index - 1] == 13 && index > start + 1 && source[index - 2] == 92)
                        if !continued { break }
                    }
                    index += 1
                }
                hide(start..<index)
                continue
            }
            if index + 1 < source.count && source[index] == 47 && source[index + 1] == 42 {
                index += 2
                while index + 1 < source.count && !(source[index] == 42 && source[index + 1] == 47) { index += 1 }
                index = min(index + 2, source.count)
                hide(start..<index)
                continue
            }
            // C++ raw strings can contain unescaped quotes and newlines.
            if index + 1 < source.count && source[index] == 82 && source[index + 1] == 34 {
                var opening = index + 2
                while opening < min(source.count, index + 19) && source[opening] != 40 && !isWhitespace(source[opening]) { opening += 1 }
                if opening < source.count && source[opening] == 40 {
                    let terminator = [UInt16(41)] + Array(source[(index + 2)..<opening]) + [34]
                    index = opening + 1
                    while index + terminator.count <= source.count && !source[index..<(index + terminator.count)].elementsEqual(terminator) { index += 1 }
                    index = min(index + terminator.count, source.count)
                    hide(start..<index)
                    continue
                }
            }
            if source[index] == 34 || source[index] == 39 {
                let quote = source[index]
                // C++ decimal digit separators are not character literals.
                if quote == 39 && index > 0 && (48...57).contains(source[index - 1]) {
                    index += 1
                    continue
                }
                index += 1
                while index < source.count {
                    if source[index] == 92 { index = min(index + 2, source.count) }
                    else if source[index] == quote { index += 1; break }
                    else { index += 1 }
                }
                hide(start..<index)
                continue
            }
            index += 1
        }
        return (result, directives)
    }
}
