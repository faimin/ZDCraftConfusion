import Foundation

struct CandidateDiff: Sendable {
    /// Review limits bound both storage and work. They are rebuilding safeguards,
    /// not values recovered from the original application's algorithms.
    static let maximumBytes = 8 * 1_024 * 1_024
    static let maximumLines = 50_000
    enum Kind: Sendable, Equatable { case context, deletion, addition }
    struct Row: Sendable, Identifiable {
        let id: Int
        let kind: Kind
        let oldLine: Int?
        let newLine: Int?
        let text: String
    }
    let rows: [Row]
    let additions: Int
    let deletions: Int
    let usedSimplifiedComparison: Bool

    static func compare(original: String, candidate: String) throws -> Self {
        guard original.utf8.count <= maximumBytes, candidate.utf8.count <= maximumBytes else {
            throw CandidatePreviewError.tooLarge
        }
        let old = original.isEmpty ? [] : original.components(separatedBy: "\n")
        let new = candidate.isEmpty ? [] : candidate.components(separatedBy: "\n")
        guard old.count <= maximumLines, new.count <= maximumLines else {
            throw CandidatePreviewError.tooLarge
        }
        try Task.checkCancellation()
        var rows: [Row] = []
        rows.reserveCapacity(old.count + new.count)
        var additions = 0
        var deletions = 0
        var simplified = false
        var remainingCells = 1_000_000

        func sameLine(_ oldIndex: Int, _ newIndex: Int) -> Bool {
            // String equality folds canonically equivalent Unicode. A review
            // must still expose edits to their exact UTF-8 representation.
            old[oldIndex].utf8.elementsEqual(new[newIndex].utf8)
        }

        func append(_ kind: Kind, _ oldIndex: Int?, _ newIndex: Int?) {
            let text = oldIndex.map { old[$0] } ?? new[newIndex!]
            rows.append(.init(id: rows.count, kind: kind, oldLine: oldIndex.map { $0 + 1 },
                             newLine: newIndex.map { $0 + 1 }, text: text))
            if kind == .addition { additions += 1 }
            if kind == .deletion { deletions += 1 }
        }

        // Only small unmatched blocks use an LCS matrix. Large blocks fall back
        // to exact remove/add rows rather than allocating quadratic memory.
        func block(_ oldRange: Range<Int>, _ newRange: Range<Int>) throws {
            try Task.checkCancellation()
            if oldRange.isEmpty {
                for index in newRange { append(.addition, nil, index) }
                return
            }
            if newRange.isEmpty {
                for index in oldRange { append(.deletion, index, nil) }
                return
            }
            let cells = (oldRange.count + 1) * (newRange.count + 1)
            guard cells <= 4_096, cells <= remainingCells else {
                simplified = true
                for index in oldRange { append(.deletion, index, nil) }
                for index in newRange { append(.addition, nil, index) }
                return
            }
            remainingCells -= cells
            let columns = newRange.count + 1
            var lengths = [Int](repeating: 0, count: cells)
            for i in stride(from: oldRange.count - 1, through: 0, by: -1) {
                for j in stride(from: newRange.count - 1, through: 0, by: -1) {
                    let index = i * columns + j
                    lengths[index] = sameLine(oldRange.lowerBound + i, newRange.lowerBound + j)
                        ? lengths[(i + 1) * columns + j + 1] + 1
                        : max(lengths[(i + 1) * columns + j], lengths[i * columns + j + 1])
                }
            }
            var i = 0
            var j = 0
            while i < oldRange.count || j < newRange.count {
                if i < oldRange.count, j < newRange.count,
                   sameLine(oldRange.lowerBound + i, newRange.lowerBound + j) {
                    append(.context, oldRange.lowerBound + i, newRange.lowerBound + j)
                    i += 1; j += 1
                } else if i < oldRange.count,
                          j == newRange.count || lengths[(i + 1) * columns + j] >= lengths[i * columns + j + 1] {
                    append(.deletion, oldRange.lowerBound + i, nil)
                    i += 1
                } else {
                    append(.addition, nil, newRange.lowerBound + j)
                    j += 1
                }
            }
        }

        var prefix = 0
        while prefix < old.count, prefix < new.count, sameLine(prefix, prefix) {
            if prefix.isMultiple(of: 1_024) { try Task.checkCancellation() }
            append(.context, prefix, prefix)
            prefix += 1
        }
        var oldEnd = old.count
        var newEnd = new.count
        while oldEnd > prefix, newEnd > prefix, sameLine(oldEnd - 1, newEnd - 1) {
            oldEnd -= 1; newEnd -= 1
        }

        // Patience anchors align unchanged unique lines in O(n log n) space/time.
        // Repeated lines inside the remaining gaps are handled by bounded LCS.
        var oldOccurrences: [String: (count: Int, index: Int)] = [:]
        var newOccurrences: [String: (count: Int, index: Int)] = [:]
        for index in prefix..<oldEnd {
            oldOccurrences[old[index]] = ((oldOccurrences[old[index]]?.count ?? 0) + 1, index)
        }
        for index in prefix..<newEnd {
            newOccurrences[new[index]] = ((newOccurrences[new[index]]?.count ?? 0) + 1, index)
        }
        var pairs: [(old: Int, new: Int)] = []
        for index in prefix..<oldEnd {
            if oldOccurrences[old[index]]?.count == 1, let found = newOccurrences[old[index]],
               found.count == 1, sameLine(index, found.index) {
                pairs.append((index, found.index))
            }
        }
        var tails: [Int] = []
        var previous = [Int](repeating: -1, count: pairs.count)
        for index in pairs.indices {
            var lower = 0
            var upper = tails.count
            while lower < upper {
                let middle = (lower + upper) / 2
                if pairs[tails[middle]].new < pairs[index].new { lower = middle + 1 }
                else { upper = middle }
            }
            if lower > 0 { previous[index] = tails[lower - 1] }
            if lower == tails.count { tails.append(index) }
            else { tails[lower] = index }
        }
        var anchors: [(old: Int, new: Int)] = []
        var cursor = tails.last ?? -1
        while cursor >= 0 {
            anchors.append(pairs[cursor])
            cursor = previous[cursor]
        }
        var oldCursor = prefix
        var newCursor = prefix
        for anchor in anchors.reversed() {
            try block(oldCursor..<anchor.old, newCursor..<anchor.new)
            append(.context, anchor.old, anchor.new)
            oldCursor = anchor.old + 1
            newCursor = anchor.new + 1
        }
        try block(oldCursor..<oldEnd, newCursor..<newEnd)
        while oldEnd < old.count {
            append(.context, oldEnd, newEnd)
            oldEnd += 1; newEnd += 1
        }
        return .init(rows: rows, additions: additions, deletions: deletions,
                     usedSimplifiedComparison: simplified)
    }
}

struct CandidateFilePreview: Sendable {
    let originalData: Data
    let original: String
    let candidate: String
    let diff: CandidateDiff
    let originalRows: [CandidateDiff.Row]
    let candidateRows: [CandidateDiff.Row]

    static func load(path: String, candidate: String, root: String) throws -> Self {
        let source = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        let directory = URL(fileURLWithPath: root).standardizedFileURL.resolvingSymlinksInPath()
        guard !root.isEmpty, source.path.hasPrefix(directory.path == "/" ? "/" : directory.path + "/") else {
            throw CandidatePreviewError.outsideProject
        }
        let values = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true else { throw CandidatePreviewError.unreadable }
        guard (values.fileSize ?? Int.max) <= CandidateDiff.maximumBytes else { throw CandidatePreviewError.tooLarge }
        let data = try Data(contentsOf: source)
        guard data.count <= CandidateDiff.maximumBytes else { throw CandidatePreviewError.tooLarge }
        guard let original = String(data: data, encoding: .utf8) else { throw CandidatePreviewError.unreadable }
        let diff = try CandidateDiff.compare(original: original, candidate: candidate)
        return .init(originalData: data, original: original, candidate: candidate, diff: diff,
                     originalRows: diff.rows.filter { $0.kind != .addition },
                     candidateRows: diff.rows.filter { $0.kind != .deletion })
    }
}

enum CandidatePreviewError: LocalizedError {
    case tooLarge, outsideProject, unreadable
    var errorDescription: String? {
        switch self {
        case .tooLarge: "文件超过预览上限（8 MiB 或 50,000 行），未启用应用；请拆分文件后重新生成候选。"
        case .outsideProject: "候选原文件不在所属项目目录内，无法安全预览。"
        case .unreadable: "无法读取 UTF-8 原文件，未启用应用。"
        }
    }
}
