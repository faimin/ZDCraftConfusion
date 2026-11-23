import Foundation

public enum ProviderKind: String, Codable, Sendable, CaseIterable {
    case openAI, anthropic, gemini, ollama, lmStudio
}

public enum ProviderError: Error, Sendable {
    case invalidConfiguration, unsupportedSchema, duplicateID, missingCredential, invalidResponse, remoteFailure
}

/// Non-secret settings only. The provider UUID is its Keychain account.
public struct ProviderConfiguration: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var name: String
    public var kind: ProviderKind
    public var baseURL: URL
    public var modelID: String
    public var scheduling: ProviderSchedulingPolicy?
    public var schedulingPolicy: ProviderSchedulingPolicy { scheduling ?? .init() }

    public init(id: UUID = UUID(), name: String, kind: ProviderKind, baseURL: URL, modelID: String,
                scheduling: ProviderSchedulingPolicy? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.baseURL = baseURL
        self.modelID = modelID
        self.scheduling = scheduling
    }

    public func validate() throws {
        try schedulingPolicy.validate()
        guard let components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !modelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProviderError.invalidConfiguration
        }
        let loopback = ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host.lowercased())
        guard components.scheme == "https" || (components.scheme == "http" && loopback) else {
            throw ProviderError.invalidConfiguration
        }
    }
}
