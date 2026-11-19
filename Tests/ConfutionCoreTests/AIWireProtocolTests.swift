import Foundation
import Testing
@testable import ConfutionCore

struct AIWireProtocolTests {
    @Test func malformedRecognizedPayloadsAndRefusalsFail() throws {
        let fixtures: [(ProviderKind, String)] = [
            (.openAI, "{\"choices\":[{\"delta\":{\"content\":123}}]}"),
            (.openAI, "{\"choices\":[{\"delta\":{\"refusal\":\"no\"}}]}"),
            (.anthropic, "{\"type\":\"content_block_delta\"}"),
            (.gemini, "{\"candidates\":[{\"content\":{\"parts\":123},\"finishReason\":\"STOP\"}]}"),
            (.ollama, "{\"message\":{\"content\":123},\"done\":true}")
        ]
        for (kind, data) in fixtures {
            #expect(throws: (any Error).self) { _ = try AIWireProtocol.decode(event: .init(event: nil, data: data), kind: kind) }
        }
    }
    @Test func buildsProtocolSpecificRequests() throws {
        let fixtures: [(ProviderKind, String, String)] = [
            (.openAI, "https://example.com/v1", "/v1/chat/completions"),
            (.lmStudio, "http://localhost:1234/v1", "/v1/chat/completions"),
            (.anthropic, "https://example.com/v1", "/v1/messages"),
            (.gemini, "https://example.com/v1beta", "/v1beta/models/test-model:streamGenerateContent"),
            (.ollama, "http://localhost:11434", "/api/chat")
        ]
        for (kind, base, path) in fixtures {
            let provider = ProviderConfiguration(name: "Test", kind: kind, baseURL: URL(string: base)!, modelID: "test-model")
            let request = try AIWireProtocol.generationRequest(provider: provider, request: .init(modelID: "test-model", systemPrompt: "rules", input: "hello"), credential: "test-token")
            #expect(request.url?.path == path)
            #expect(request.httpMethod == "POST")
            #expect(!(request.url?.absoluteString.contains("test-token") ?? true))
            let data = try #require(request.httpBody)
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            if kind == .gemini {
                #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "test-token")
                #expect(request.url?.query == "alt=sse")
                #expect(body["systemInstruction"] != nil)
                #expect(body["contents"] != nil)
            } else {
                #expect(body["model"] as? String == "test-model")
                #expect(body["stream"] as? Bool == true)
                let messages = try #require(body["messages"] as? [[String: Any]])
                #expect(messages.last?["content"] as? String == "hello")
                if kind == .anthropic {
                    #expect(body["system"] as? String == "rules")
                    #expect(request.value(forHTTPHeaderField: "x-api-key") == "test-token")
                } else {
                    #expect(messages.first?["content"] as? String == "rules")
                    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
                }
            }
        }
    }

    @Test func cloudRequiresCredentialAndHeadersRejectNewlines() throws {
        for kind in [ProviderKind.openAI, .anthropic, .gemini] {
            let provider = ProviderConfiguration(name: "Test", kind: kind, baseURL: URL(string: "https://example.com/v1")!, modelID: "m")
            for credential: String? in [nil, "", "a\r\nb"] {
                #expect(throws: (any Error).self) {
                    _ = try AIWireProtocol.generationRequest(provider: provider, request: .init(modelID: "m", systemPrompt: "s", input: "i"), credential: credential)
                }
            }
        }
    }

    @Test func decodesTextAndTerminalEvents() throws {
        let fixtures: [(ProviderKind, String?, String, [GenerationEvent])] = [
            (.openAI, nil, "{\"choices\":[{\"index\":0,\"delta\":{\"content\":\"hello\"},\"finish_reason\":null}]}", [.text("hello")]),
            (.lmStudio, nil, "[DONE]", [.finished]),
            (.anthropic, "content_block_delta", "{\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"hello\"}}", [.text("hello")]),
            (.anthropic, "message_stop", "{\"type\":\"message_stop\"}", [.finished]),
            (.gemini, nil, "{\"candidates\":[{\"index\":0,\"content\":{\"parts\":[{\"text\":\"hello\"}]},\"finishReason\":\"STOP\"}]}", [.text("hello"), .finished]),
            (.ollama, nil, "{\"message\":{\"content\":\"hello\"},\"done\":true}", [.text("hello"), .finished])
        ]
        for (kind, name, data, expected) in fixtures {
            #expect(try AIWireProtocol.decode(event: .init(event: name, data: data), kind: kind) == expected)
        }
    }

    @Test func rejectsErrorsAndUnusableOutput() throws {
        for kind in ProviderKind.allCases {
            for data in ["invalid", "{\"error\":{\"message\":\"sensitive\"}}"] {
                #expect(throws: (any Error).self) { _ = try AIWireProtocol.decode(event: .init(event: nil, data: data), kind: kind) }
            }
        }
        #expect(throws: (any Error).self) {
            _ = try AIWireProtocol.decode(event: .init(event: nil, data: "{\"choices\":[{\"delta\":{},\"finish_reason\":\"length\"}]}"), kind: .openAI)
        }
        #expect(throws: (any Error).self) {
            _ = try AIWireProtocol.decode(event: .init(event: nil, data: "{\"candidates\":[{\"finishReason\":\"SAFETY\"}]}"), kind: .gemini)
        }
    }
}
