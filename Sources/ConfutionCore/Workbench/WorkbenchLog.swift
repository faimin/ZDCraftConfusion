import Foundation

public enum WorkbenchLogLevel: String, Codable, Sendable, CaseIterable {
    case info, error
}

/// Allowlisted event codes rather than arbitrary strings/redaction regexes.
/// No API accepts source, paths, credentials or raw diagnostic descriptions.
public enum WorkbenchLogEvent: String, Codable, Sendable {
    case ready, scanSucceeded, scanFailed, scanCancelled, restored, restoreFailed, recordsUnreadable

    public var level: WorkbenchLogLevel {
        switch self {
        case .scanFailed, .restoreFailed, .recordsUnreadable: .error
        default: .info
        }
    }
    public var message: String {
        switch self {
        case .ready: "工作台已就绪；日志不记录源码、密钥和项目路径。"
        case .scanSucceeded: "扫描完成。"
        case .scanFailed: "扫描失败，请检查项目权限和扫描限额。"
        case .scanCancelled: "扫描已取消。"
        case .restored: "所确认的事务已恢复。"
        case .restoreFailed: "恢复失败或发生内容冲突；未强制覆盖外部修改。"
        case .recordsUnreadable: "部分本地记录无法读取；原记录未删除。"
        }
    }
}

public struct WorkbenchLogEntry: Codable, Sendable, Identifiable {
    public let id: UUID
    public let timestamp: Date
    public let event: WorkbenchLogEvent
    public var level: WorkbenchLogLevel { event.level }
    public var message: String { event.message }
}

public struct WorkbenchLog: Sendable {
    public private(set) var entries: [WorkbenchLogEntry] = []
    public init() {}

    public mutating func append(_ event: WorkbenchLogEvent) {
        entries.append(.init(id: UUID(), timestamp: Date(), event: event))
        if entries.count > 200 { entries.removeFirst(entries.count - 200) }
    }
    public mutating func clear() { entries = [] }
    public func filtered(level: WorkbenchLogLevel? = nil, query: String = "") -> [WorkbenchLogEntry] {
        guard query.utf8.count <= 512 else { return [] }
        return entries.filter { (level == nil || $0.level == level) && (query.isEmpty || $0.message.localizedCaseInsensitiveContains(query) || $0.event.rawValue.localizedCaseInsensitiveContains(query)) }
    }
    public func export(level: WorkbenchLogLevel? = nil, query: String = "") throws -> Data {
        struct Envelope: Encodable { let schemaVersion: Int; let entries: [WorkbenchLogEntry] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(Envelope(schemaVersion: 1, entries: filtered(level: level, query: query)))
    }
}
