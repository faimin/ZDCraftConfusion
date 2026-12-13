import Foundation

/// Original input budgeting uses o200k_base and language declaration
/// boundaries. Range-based merging here preserves untouched enclosing syntax;
/// exact original parser/merge equivalence is still under investigation.
enum SourceChunker {
    struct Chunk: Sendable {
        let byteRange: Range<Int>
        let code: String
        let context: String
        let wholeFile: Bool
    }

    static func prepare(code: String, file: SourceFileRef, tokenLimit: Int) async throws -> [Chunk] {
        if try SourceTokenizer.shared.countCheckingCancellation(code) < tokenLimit {
            return [Chunk(byteRange: 0..<code.utf8.count, code: code, context: "", wholeFile: true)]
        }
        var structure: Any?
        if file.absolutePath.hasSuffix(".swift") {
            guard let binary = ProcessRunner.which("sourcekitten") else {
                throw APIClientError.other("Swift文件超过输入上限，需要SourceKitten按声明拆分；未截断或提交该文件")
            }
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("chunk-\(UUID()).swift")
            defer { try? FileManager.default.removeItem(at: temporary) }
            try code.write(to: temporary, atomically: true, encoding: .utf8)
            let result = await ProcessRunner.run(executable: binary, arguments: ["structure", "--file", temporary.path],
                environment: ProcessRunner.augmentedEnvironment(), timeoutSeconds: 60)
            guard result.status == 0, let data = result.stdout.data(using: .utf8) else {
                throw APIClientError.other("SourceKitten解析失败：\(result.stderr.prefix(1000))")
            }
            structure = try JSONSerialization.jsonObject(with: data)
        }
        return try split(code: code, path: file.absolutePath, tokenLimit: tokenLimit, swiftStructure: structure)
    }

    static func split(code: String, path: String, tokenLimit: Int, swiftStructure: Any? = nil) throws -> [Chunk] {
        guard tokenLimit > 0 else { throw APIClientError.other("输入Token上限必须大于0") }
        let bytes = Data(code.utf8)
        if try SourceTokenizer.shared.countCheckingCancellation(code) < tokenLimit {
            return [.init(byteRange: 0..<bytes.count, code: code, context: "", wholeFile: true)]
        }
        var ranges: [(Range<Int>, String)] = []
        if path.hasSuffix(".swift") {
            func visit(_ node: Any, context: String) throws {
                if let list = node as? [Any] { for child in list { try visit(child, context: context) }; return }
                guard let item = node as? [String: Any] else { return }
                let kind = item["key.kind"] as? String ?? ""
                let name = item["key.name"] as? String ?? ""
                if kind.contains(".decl."), let start = item["key.offset"] as? Int,
                   let length = item["key.length"] as? Int, start >= 0, length > 0, start <= bytes.count, length <= bytes.count - start,
                   let text = String(data: bytes.subdata(in: start..<(start + length)), encoding: .utf8) {
                    if try SourceTokenizer.shared.countCheckingCancellation(text) < tokenLimit {
                        ranges.append((start..<(start + length), context)); return
                    }
                    guard item["key.substructure"] != nil else { throw APIClientError.other("单个Swift声明超过输入上限：\(name)") }
                }
                if let children = item["key.substructure"] { try visit(children, context: context.isEmpty ? name : context + "." + name) }
            }
            guard let swiftStructure else { throw APIClientError.other("缺少Swift语法结构，无法可靠拆分大文件") }
            try visit(swiftStructure, context: "")
        } else if path.hasSuffix(".dart") {
            let masked = maskLiteralsAndComments(code)
            let pattern = #"((?:@\w+(?:\([^)]*\))?\s*)*(?:abstract\s+)?(?:class|mixin|extension)\s+\w+[^\{]*\{)"#
            let regex = try NSRegularExpression(pattern: pattern)
            let matches = regex.matches(in: masked, range: NSRange(masked.startIndex..., in: masked))
            let starts = matches.compactMap { match -> Int? in
                guard let range = Range(match.range, in: code) else { return nil }
                return code.utf8.distance(from: code.utf8.startIndex, to: range.lowerBound.samePosition(in: code.utf8)!)
            }
            ranges = starts.enumerated().map { i, start in (start..<(i + 1 < starts.count ? starts[i + 1] : bytes.count), "") }
        } else {
            let masked = maskLiteralsAndComments(code)
            let units = Array(masked.utf16)
            let regex = try NSRegularExpression(pattern: #"(?m)^[ \t]*[-+][ \t]*\([^)\r\n]+\)[ \t]*[A-Za-z_][A-Za-z0-9_]*[^;{}]*\{"#)
            var previousEnd = 0
            for match in regex.matches(in: masked, range: NSRange(location: 0, length: units.count)) where match.range.location >= previousEnd {
                var depth = 1, end = NSMaxRange(match.range)
                while end < units.count && depth > 0 {
                    if units[end] == 123 { depth += 1 }
                    if units[end] == 125 { depth -= 1 }
                    end += 1
                }
                guard depth == 0, let range = Range(NSRange(location: match.range.location, length: end - match.range.location), in: code) else { continue }
                previousEnd = end
                let startByte = code.utf8.distance(from: code.utf8.startIndex, to: range.lowerBound.samePosition(in: code.utf8)!)
                let endByte = code.utf8.distance(from: code.utf8.startIndex, to: range.upperBound.samePosition(in: code.utf8)!)
                ranges.append((startByte..<endByte, "所属Objective-C实现"))
            }
        }
        guard !ranges.isEmpty else { throw APIClientError.other("文件超过输入上限，未找到可可靠拆分的声明；未截断代码") }
        var chunks: [Chunk] = []
        var previousEnd = 0
        for (range, context) in ranges.sorted(by: { $0.0.lowerBound < $1.0.lowerBound }) {
            guard range.lowerBound >= previousEnd, range.upperBound <= bytes.count,
                  let text = String(data: bytes.subdata(in: range), encoding: .utf8) else { throw APIClientError.other("拆分声明范围无效") }
            guard try SourceTokenizer.shared.countCheckingCancellation(text) < tokenLimit else { throw APIClientError.other("单个声明仍超过输入Token上限，请提高上限；未截断代码") }
            chunks.append(.init(byteRange: range, code: text, context: context, wholeFile: false))
            previousEnd = range.upperBound
        }
        return chunks
    }

    static func merge(original: String, chunks: [Chunk], replacements: [String]) throws -> String {
        guard chunks.count == replacements.count else { throw APIClientError.other("代码块结果不完整，未合并") }
        let source = Data(original.utf8)
        var output = Data(), cursor = 0
        for (chunk, replacement) in zip(chunks, replacements) {
            guard chunk.byteRange.lowerBound >= cursor, chunk.byteRange.upperBound <= source.count else { throw APIClientError.other("代码块范围冲突") }
            output.append(source.subdata(in: cursor..<chunk.byteRange.lowerBound))
            output.append(contentsOf: replacement.utf8)
            cursor = chunk.byteRange.upperBound
        }
        output.append(source.subdata(in: cursor..<source.count))
        guard let text = String(data: output, encoding: .utf8) else { throw APIClientError.other("合并结果编码无效") }
        return text
    }

    static func maskLiteralsAndComments(_ code: String) -> String {
        let units = Array(code.utf16)
        var result = units, i = 0
        func blank(_ start: Int, _ end: Int) { for j in start..<end where units[j] != 10 && units[j] != 13 { result[j] = 32 } }
        while i < units.count {
            if i + 1 < units.count && units[i] == 47 && units[i + 1] == 47 {
                let start = i; i += 2
                while i < units.count && units[i] != 10 { i += 1 }
                blank(start, i)
            } else if i + 1 < units.count && units[i] == 47 && units[i + 1] == 42 {
                let start = i; i += 2; var depth = 1
                while i < units.count && depth > 0 {
                    if i + 1 < units.count && units[i] == 47 && units[i + 1] == 42 { depth += 1; i += 2 }
                    else if i + 1 < units.count && units[i] == 42 && units[i + 1] == 47 { depth -= 1; i += 2 }
                    else { i += 1 }
                }
                blank(start, i)
            } else if units[i] == 34 || units[i] == 39 {
                let start = i, quote = units[i]
                let triple = i + 2 < units.count && units[i + 1] == quote && units[i + 2] == quote
                i += triple ? 3 : 1
                while i < units.count {
                    if units[i] == 92 { i = min(i + 2, units.count); continue }
                    if units[i] == quote && (!triple || (i + 2 < units.count && units[i + 1] == quote && units[i + 2] == quote)) { i += triple ? 3 : 1; break }
                    i += 1
                }
                blank(start, i)
            } else { i += 1 }
        }
        return String(decoding: result, as: UTF16.self)
    }
}
