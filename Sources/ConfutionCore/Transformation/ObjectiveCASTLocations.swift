import Foundation

/// Interprets Clang's ordered `inner` stream, never Dictionary iteration order.
enum ObjectiveCASTLocations {
    struct LocatedNode {
        let file: String
        let start: Int
        let end: Int
        let node: [String: Any]
    }

    static func collect(tree: [String: Any], inputPath: String, allowedFiles: Set<String>) throws -> [LocatedNode] {
        guard allowedFiles.contains(inputPath), (1...64).contains(allowedFiles.count) else { throw SwiftSymbolError.unsupported }
        var currentFile = inputPath
        var results: [LocatedNode] = []
        var visited = 0
        func location(_ value: [String: Any]) throws -> (String, Int?) {
            guard value["spellingLoc"] == nil, value["expansionLoc"] == nil,
                  value["presumedLoc"] == nil, value["presumedFile"] == nil else { throw SwiftSymbolError.unsupported }
            if let explicit = value["file"] {
                guard let path = explicit as? String, allowedFiles.contains(path) else { throw SwiftSymbolError.unsupported }
                currentFile = path
            }
            if let offset = value["offset"] {
                guard let number = offset as? Int, number >= 0 else { throw SwiftSymbolError.ambiguousReference }
                return (currentFile, number)
            }
            return (currentFile, nil)
        }
        func visit(_ node: [String: Any], depth: Int) throws {
            try Task.checkCancellation()
            visited += 1
            guard depth <= 256, visited <= 100_000 else { throw SwiftSymbolError.unsupported }
            if let loc = node["loc"] as? [String: Any] { _ = try location(loc) }
            var begin: (String, Int?)?, end: (String, Int?)?
            if let range = node["range"] as? [String: Any] {
                if let value = range["begin"] as? [String: Any] { begin = try location(value) }
                if let value = range["end"] as? [String: Any] { end = try location(value) }
            }
            if node["isImplicit"] as? Bool != true,
               ["ObjCMethodDecl", "ObjCMessageExpr"].contains(node["kind"] as? String ?? ""), node["range"] != nil {
                guard let begin, let end, let start = begin.1, let finish = end.1,
                      begin.0 == end.0, start <= finish, results.count < 10_000 else { throw SwiftSymbolError.ambiguousReference }
                results.append(.init(file: begin.0, start: start, end: finish, node: node))
            }
            if let children = node["inner"] {
                guard let array = children as? [[String: Any]] else { throw SwiftSymbolError.unsupported }
                for child in array { try visit(child, depth: depth + 1) }
            }
        }
        try visit(tree, depth: 0)
        return results
    }
}
