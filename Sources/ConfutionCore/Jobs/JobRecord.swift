import Foundation

public enum JobStatus: String, Codable, Sendable {
    case pending, running, cancelling, cancelled, succeeded, failed
}

public struct JobRecord: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public let projectRoot: URL
    public let toolID: String
    public var status: JobStatus
    public var updatedAt: Date

    public init(id: UUID = UUID(), projectRoot: URL, toolID: String, status: JobStatus = .pending, updatedAt: Date = Date()) {
        self.id = id
        self.projectRoot = projectRoot
        self.toolID = toolID
        self.status = status
        self.updatedAt = updatedAt
    }
}
