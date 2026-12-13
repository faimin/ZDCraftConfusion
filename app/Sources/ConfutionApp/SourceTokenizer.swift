import CryptoKit
import Foundation

/// Native byte-pair counter for the original o200k_base encoding.
/// Vocabulary SHA-256 is checked so a damaged table cannot change chunk limits.
struct SourceTokenizer: Sendable {
    static let shared = SourceTokenizer()
    private let ranks: [Data: Int]
    private let pretokenizer: NSRegularExpression
    var usesExactEncoding: Bool { !ranks.isEmpty }

    private init() {
        let pattern = #"[^\r\n\p{L}\p{N}]?[\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]*[\p{Ll}\p{Lm}\p{Lo}\p{M}]+(?i:'s|'t|'re|'ve|'m|'ll|'d)?|[^\r\n\p{L}\p{N}]?[\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]+[\p{Ll}\p{Lm}\p{Lo}\p{M}]*(?i:'s|'t|'re|'ve|'m|'ll|'d)?|\p{N}{1,3}| ?[^\s\p{L}\p{N}]+[\r\n/]*|\s*[\r\n]+|\s+(?!\S)|\s+"#
        pretokenizer = try! NSRegularExpression(pattern: pattern)
        let url = Bundle.module.url(forResource: "o200k_base", withExtension: "tiktoken")
        var values: [Data: Int] = [:]
        if let url, let data = try? Data(contentsOf: url),
           SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == "446a9538cb6c348e3516120d7c08b09f57c36495e2acfffe59a5bf8b0cfb1a2d",
           let text = String(data: data, encoding: .utf8) {
            values.reserveCapacity(199_998)
            for line in text.split(separator: "\n") {
                let parts = line.split(separator: " ")
                if parts.count == 2, let bytes = Data(base64Encoded: String(parts[0])), let rank = Int(parts[1]) { values[bytes] = rank }
            }
        }
        ranks = values
    }

    func count(_ text: String) -> Int {
        countTokens(text, checkCancellation: {})
    }

    /// The throwing path is used by source chunking so cancelling a run also
    /// interrupts large lexical pieces, without ever returning a partial count.
    func countCheckingCancellation(_ text: String) throws -> Int {
        try countTokens(text, checkCancellation: { try Task.checkCancellation() })
    }

    private func countTokens(_ text: String, checkCancellation: () throws -> Void) rethrows -> Int {
        try checkCancellation()
        // Original calculate_token_length @0x101ba15e4 uses len(text)//4
        // if its encoding could not be initialized.
        guard usesExactEncoding else { return text.unicodeScalars.count / 4 }
        var total = 0
        for match in pretokenizer.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            try checkCancellation()
            guard let range = Range(match.range, in: text) else { continue }
            let bytes = Data(text[range].utf8)
            if ranks[bytes] != nil { total += 1; continue }
            total += try countPiece(bytes, checkCancellation: checkCancellation)
        }
        return total
    }

    private struct Piece {
        let start: Int
        var end: Int
        var previous: Int
        var next: Int
        var generation = 0
        var active = true
    }

    private struct Pair {
        let rank: Int
        let left: Int
        let right: Int
        let leftGeneration: Int
        let rightGeneration: Int

        func precedes(_ other: Pair) -> Bool {
            rank < other.rank || (rank == other.rank && left < other.left)
        }
    }

    private struct PairHeap {
        var values: [Pair] = []
        mutating func push(_ pair: Pair) {
            values.append(pair)
            var index = values.count - 1
            while index > 0 {
                let parent = (index - 1) / 2
                guard values[index].precedes(values[parent]) else { break }
                values.swapAt(index, parent)
                index = parent
            }
        }
        mutating func pop() -> Pair? {
            guard !values.isEmpty else { return nil }
            if values.count == 1 { return values.removeLast() }
            let first = values[0]
            values[0] = values.removeLast()
            var index = 0
            while index * 2 + 1 < values.count {
                var child = index * 2 + 1
                if child + 1 < values.count, values[child + 1].precedes(values[child]) { child += 1 }
                guard values[child].precedes(values[index]) else { break }
                values.swapAt(index, child)
                index = child
            }
            return first
        }
    }

    private func countPiece(_ bytes: Data, checkCancellation: () throws -> Void) rethrows -> Int {
        guard bytes.count > 1 else { return bytes.count }
        var pieces = (0..<bytes.count).map {
            Piece(start: $0, end: $0 + 1, previous: $0 - 1, next: $0 + 1 < bytes.count ? $0 + 1 : -1)
        }
        var heap = PairHeap()
        heap.values.reserveCapacity(bytes.count * 2)
        func pair(at left: Int) -> Pair? {
            guard left >= 0, pieces[left].active else { return nil }
            let right = pieces[left].next
            guard right >= 0, let rank = ranks[bytes.subdata(in: pieces[left].start..<pieces[right].end)] else { return nil }
            return Pair(rank: rank, left: left, right: right,
                        leftGeneration: pieces[left].generation, rightGeneration: pieces[right].generation)
        }
        for index in 0..<(pieces.count - 1) {
            if index & 255 == 0 { try checkCancellation() }
            if let candidate = pair(at: index) { heap.push(candidate) }
        }
        var count = pieces.count
        var iterations = 0
        while let candidate = heap.pop() {
            iterations += 1
            if iterations & 255 == 0 { try checkCancellation() }
            let left = candidate.left, right = candidate.right
            guard pieces[left].active, pieces[right].active, pieces[left].next == right,
                  pieces[left].generation == candidate.leftGeneration,
                  pieces[right].generation == candidate.rightGeneration else { continue }
            pieces[left].end = pieces[right].end
            pieces[left].next = pieces[right].next
            pieces[left].generation += 1
            pieces[right].active = false
            let next = pieces[left].next
            if next >= 0 { pieces[next].previous = left }
            count -= 1
            if let previous = pair(at: pieces[left].previous) { heap.push(previous) }
            if let following = pair(at: left) { heap.push(following) }
        }
        try checkCancellation()
        return count
    }
}
