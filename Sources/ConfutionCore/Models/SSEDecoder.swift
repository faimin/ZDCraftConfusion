import Foundation

public struct SSEEvent: Sendable, Equatable {
    public let event: String?
    public let data: String

    public init(event: String?, data: String) {
        self.event = event
        self.data = data
    }
}

public enum SSEError: Error, Sendable {
    case limitExceeded, invalidUTF8
}

/// Incremental, bounded parser for SSE message payloads, not a network client.
public struct SSEDecoder: Sendable {
    private let limit: Int
    private var line: [UInt8] = []
    private var fields: [String] = []
    private var eventName: String?
    private var eventBytes = 0
    private var previousCR = false
    private var firstLine = true

    public init(maxEventBytes: Int = 1_048_576) {
        limit = max(1, maxEventBytes)
    }

    public mutating func append(_ data: Data) throws -> [SSEEvent] {
        var events: [SSEEvent] = []
        for byte in data {
            if previousCR {
                previousCR = false
                if byte == 10 { continue }
            }
            if byte == 10 || byte == 13 {
                if let event = try consumeLine() { events.append(event) }
                previousCR = byte == 13
            } else {
                guard line.count < limit else { throw SSEError.limitExceeded }
                line.append(byte)
            }
        }
        return events
    }

    public mutating func finish() throws -> [SSEEvent] {
        var events: [SSEEvent] = []
        if !line.isEmpty, let event = try consumeLine() { events.append(event) }
        if let event = dispatch() { events.append(event) }
        return events
    }

    private mutating func consumeLine() throws -> SSEEvent? {
        guard var text = String(bytes: line, encoding: .utf8) else { throw SSEError.invalidUTF8 }
        line.removeAll(keepingCapacity: true)
        if firstLine {
            firstLine = false
            if text.first == "\u{feff}" { text.removeFirst() }
        }
        if text.isEmpty { return dispatch() }
        if text.hasPrefix(":") { return nil }
        let parts = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let key = String(parts[0])
        var value = parts.count > 1 ? String(parts[1]) : ""
        if value.first == " " { value.removeFirst() }
        if key == "data" || key == "event" {
            let size = value.utf8.count + 1
            guard size <= limit, eventBytes <= limit - size else { throw SSEError.limitExceeded }
            eventBytes += size
            if key == "data" { fields.append(value) }
            else { eventName = value }
        }
        return nil
    }

    private mutating func dispatch() -> SSEEvent? {
        let event = fields.isEmpty ? nil : SSEEvent(event: eventName, data: fields.joined(separator: "\n"))
        fields.removeAll(keepingCapacity: true)
        eventName = nil
        eventBytes = 0
        return event
    }
}
