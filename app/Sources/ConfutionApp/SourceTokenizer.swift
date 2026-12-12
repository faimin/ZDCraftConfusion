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
        // Original calculate_token_length @0x101ba15e4 uses len(text)//4
        // if its encoding could not be initialized.
        guard usesExactEncoding else { return text.unicodeScalars.count / 4 }
        var total = 0
        for match in pretokenizer.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            let bytes = Data(text[range].utf8)
            if ranks[bytes] != nil { total += 1; continue }
            var pieces = bytes.map { Data([$0]) }
            while pieces.count > 1 {
                var bestRank = Int.max, bestIndex: Int?
                for i in 0..<(pieces.count - 1) {
                    if let rank = ranks[pieces[i] + pieces[i + 1]], rank < bestRank { bestRank = rank; bestIndex = i }
                }
                guard let i = bestIndex else { break }
                pieces[i].append(pieces[i + 1])
                pieces.remove(at: i + 1)
            }
            total += pieces.count
        }
        return total
    }
}
