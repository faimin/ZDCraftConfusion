import Foundation

/// Exact base names/selectors, shared across owners and overloads. No regex.
struct InjectionSymbolFilter {
    private let includes: Set<String>
    private let excludes: Set<String>

    init(including: [String], excluding: [String]) throws {
        guard including.count <= 64, excluding.count <= 64 - including.count else {
            throw SwiftInjectionError.unsupportedInput
        }
        for name in including + excluding {
            guard !name.isEmpty, name.utf8.count <= 256 else { throw SwiftInjectionError.unsupportedInput }
            let parts = name.split(separator: ":", omittingEmptySubsequences: false)
            let components = name.hasSuffix(":") ? parts.dropLast() : parts[...]
            guard !name.contains(":") || name.hasSuffix(":"), components.allSatisfy({ part in
                let bytes = Array(part.utf8)
                guard let first = bytes.first, first == 95 || (65...90).contains(first) || (97...122).contains(first) else { return false }
                return bytes.allSatisfy { $0 == 95 || (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) }
            }) else { throw SwiftInjectionError.unsupportedInput }
        }
        includes = Set(including)
        excludes = Set(excluding)
    }

    func accepts(_ name: String) -> Bool {
        (includes.isEmpty || includes.contains(name)) && !excludes.contains(name)
    }
}
