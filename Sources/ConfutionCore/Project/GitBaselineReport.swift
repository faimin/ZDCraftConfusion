import Foundation

public enum GitBlobClassification: String, Sendable {
    case text, binary, oversized, unsupported, unavailable, lfsPointer
}

public struct GitBaselineReportItem: Sendable, Identifiable {
    public var id: String { entry.path }
    public let entry: GitBaselineEntry
    public let classification: GitBlobClassification
}

public struct GitBaselineReport: Sendable {
    public let baseCommitID: String
    public let targetCommitID: String
    public let items: [GitBaselineReportItem]
}
