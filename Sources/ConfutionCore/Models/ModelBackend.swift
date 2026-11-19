import Foundation

public struct ModelDescriptor: Sendable, Identifiable {
    public let id: String
    public let name: String
    public let source: String
    public let canGenerate: Bool
}

public struct GenerationRequest: Sendable {
    public let modelID: String
    public let systemPrompt: String
    public let input: String

    public init(modelID: String, systemPrompt: String, input: String) {
        self.modelID = modelID
        self.systemPrompt = systemPrompt
        self.input = input
    }
}

public enum GenerationEvent: Sendable, Equatable {
    case text(String)
    case finished
}

public protocol ModelBackend: Sendable {
    func listModels() async throws -> [ModelDescriptor]
    func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error>
}
