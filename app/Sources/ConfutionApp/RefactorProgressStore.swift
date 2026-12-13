import Foundation
import CryptoKit

/// One atomic entry per file keeps checkpoints proportional to completed work.
/// Configuration and project identity are represented only by SHA-256 digests.
actor RefactorProgressStore {
    private struct Entry: Codable {
        let relativePath: String
        let sourceSHA256: String
        let candidate: String
        let candidateSHA256: String
    }

    private struct Context: Encodable {
        let schema = 1
        let provider: String
        let apiURL: String
        let model: String
        let multimodal: Bool
        let maxInputTokens: Int
        let maxOutputTokens: Int
        let agentName: String?
        let agentCommand: String?
        let agentEffort: String?
        let build: BuildValidationSettings
        let blacklist: [String]
        let unprotectedDirectories: [String]
        let protectedIdentifiers: [String]
        let returnsSource: Bool
        let delivery: String
    }

    private let directory: URL?
    private var memory: [String: [String: Entry]] = [:]

    init(directory: URL? = nil) { self.directory = directory }

    nonisolated static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Confution/RefactorProgress", isDirectory: true)
    }

    nonisolated static func context(config: APIConfig, build: BuildValidationSettings,
                                    blacklist: [String], unprotectedDirectories: [String],
                                    protection: SymbolProtection, returnsSource: Bool,
                                    delivery: RefactorRules.Delivery) throws -> String {
        let deliveryName: String
        switch delivery {
        case .apiResponse: deliveryName = "apiResponse"
        case .agentResponse: deliveryName = "agentResponse"
        case .agentFileEdit: deliveryName = "agentFileEdit"
        }
        let value = Context(provider: config.provider, apiURL: config.apiURL, model: config.model,
            multimodal: config.multimodal, maxInputTokens: config.maxInputTokens,
            maxOutputTokens: config.maxOutputTokens, agentName: config.agentName,
            agentCommand: config.agentCommand, agentEffort: config.agentEffort,
            build: build, blacklist: blacklist.sorted(),
            unprotectedDirectories: unprotectedDirectories.sorted(),
            protectedIdentifiers: protection.identifiers.sorted(), returnsSource: returnsSource,
            delivery: deliveryName)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return digest(try encoder.encode(value))
    }

    func candidate(root: String, context: String, relativePath: String, source: Data) throws -> String? {
        let rootID = Self.rootID(root)
        let key = rootID + "/" + context
        let entry: Entry?
        if let directory {
            let path = entryURL(directory: directory, rootID: rootID, context: context, relativePath: relativePath)
            guard FileManager.default.fileExists(atPath: path.path) else { return nil }
            entry = try JSONDecoder().decode(Entry.self, from: Data(contentsOf: path))
        } else { entry = memory[key]?[relativePath] }
        guard let entry, entry.relativePath == relativePath, entry.sourceSHA256 == Self.digest(source),
              entry.candidateSHA256 == Self.digest(Data(entry.candidate.utf8)) else { return nil }
        return entry.candidate
    }

    func save(root: String, context: String, relativePath: String, source: Data, candidate: String) throws {
        try Task.checkCancellation()
        let rootID = Self.rootID(root)
        let entry = Entry(relativePath: relativePath, sourceSHA256: Self.digest(source), candidate: candidate,
                          candidateSHA256: Self.digest(Data(candidate.utf8)))
        if let directory {
            let path = entryURL(directory: directory, rootID: rootID, context: context, relativePath: relativePath)
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(entry).write(to: path, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
        } else { memory[rootID + "/" + context, default: [:]][relativePath] = entry }
    }

    func clear(root: String) throws {
        let rootID = Self.rootID(root)
        memory = memory.filter { !$0.key.hasPrefix(rootID + "/") }
        if let directory {
            let project = directory.appendingPathComponent(rootID, isDirectory: true)
            if FileManager.default.fileExists(atPath: project.path) { try FileManager.default.removeItem(at: project) }
        }
    }

    private func entryURL(directory: URL, rootID: String, context: String, relativePath: String) -> URL {
        directory.appendingPathComponent(rootID, isDirectory: true)
            .appendingPathComponent(Self.digest(Data(context.utf8)), isDirectory: true)
            .appendingPathComponent(Self.digest(Data(relativePath.utf8)) + ".json")
    }

    private nonisolated static func rootID(_ root: String) -> String {
        digest(Data(URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL.path.utf8))
    }

    private nonisolated static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
