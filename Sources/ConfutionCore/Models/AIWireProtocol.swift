import Foundation

public enum AIWireProtocol {
    public static func generationRequest(provider: ProviderConfiguration, request: GenerationRequest, credential: String?) throws -> URLRequest {
        try provider.validate()
        guard !request.modelID.isEmpty else { throw ProviderError.invalidConfiguration }
        let token = credential?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let credential, credential.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) { throw ProviderError.missingCredential }
        if [.openAI, .anthropic, .gemini].contains(provider.kind), token?.isEmpty != false { throw ProviderError.missingCredential }
        var url = provider.baseURL
        var body: [String: Any]
        switch provider.kind {
        case .openAI, .lmStudio, .ollama:
            url.append(path: provider.kind == .ollama ? "api/chat" : "chat/completions")
            body = ["model": request.modelID, "stream": true, "messages": [
                ["role": "system", "content": request.systemPrompt], ["role": "user", "content": request.input]]]
        case .anthropic:
            url.append(path: "messages")
            body = ["model": request.modelID, "stream": true, "max_tokens": 4096, "system": request.systemPrompt,
                    "messages": [["role": "user", "content": request.input]]]
        case .gemini:
            // A model identifier is one path component, never a URL or traversal.
            guard request.modelID.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil,
                  request.modelID != ".", request.modelID != ".." else { throw ProviderError.invalidConfiguration }
            url.append(path: "models/\(request.modelID):streamGenerateContent")
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            components.queryItems = [.init(name: "alt", value: "sse")]
            url = components.url!
            body = ["systemInstruction": ["parts": [["text": request.systemPrompt]]],
                    "contents": [["role": "user", "parts": [["text": request.input]]]]]
        }
        var result = URLRequest(url: url)
        result.httpMethod = "POST"
        result.timeoutInterval = 120
        result.setValue("application/json", forHTTPHeaderField: "Content-Type")
        result.setValue(provider.kind == .ollama ? "application/x-ndjson" : "text/event-stream", forHTTPHeaderField: "Accept")
        if let token, !token.isEmpty {
            switch provider.kind {
            case .anthropic: result.setValue(token, forHTTPHeaderField: "x-api-key")
            case .gemini: result.setValue(token, forHTTPHeaderField: "x-goog-api-key")
            default: result.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
        }
        if provider.kind == .anthropic { result.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version") }
        result.httpBody = try JSONSerialization.data(withJSONObject: body)
        return result
    }

    public static func decode(event: SSEEvent, kind: ProviderKind) throws -> [GenerationEvent] {
        if [.openAI, .lmStudio].contains(kind), event.data == "[DONE]" { return [.finished] }
        guard let object = try? JSONSerialization.jsonObject(with: Data(event.data.utf8)) as? [String: Any] else {
            throw ProviderError.invalidResponse
        }
        guard object["error"] == nil, event.event != "error" else { throw ProviderError.remoteFailure }
        var result: [GenerationEvent] = []
        switch kind {
        case .openAI, .lmStudio:
            guard let choices = object["choices"] as? [[String: Any]] else { throw ProviderError.invalidResponse }
            for choice in choices where (choice["index"] as? Int ?? 0) == 0 {
                if let reason = choice["finish_reason"] as? String, reason != "stop" { throw ProviderError.remoteFailure }
                guard let delta = choice["delta"] as? [String: Any] else { throw ProviderError.invalidResponse }
                if let refusal = delta["refusal"], !(refusal is NSNull) { throw ProviderError.remoteFailure }
                if let content = delta["content"], !(content is NSNull), !(content is String) { throw ProviderError.invalidResponse }
                if delta["tool_calls"] != nil { throw ProviderError.invalidResponse }
                if let text = delta["content"] as? String, !text.isEmpty { result.append(.text(text)) }
            }
        case .anthropic:
            guard let type = object["type"] as? String else { throw ProviderError.invalidResponse }
            if type == "message_stop" { return [.finished] }
            if type == "content_block_delta" {
                guard let delta = object["delta"] as? [String: Any], delta["type"] is String else { throw ProviderError.invalidResponse }
            }
            if type == "content_block_delta", let delta = object["delta"] as? [String: Any], delta["type"] as? String == "text_delta" {
                guard let text = delta["text"] as? String else { throw ProviderError.invalidResponse }
                result.append(.text(text))
            }
            if type == "message_delta", let delta = object["delta"] as? [String: Any], let reason = delta["stop_reason"] as? String,
               !["end_turn", "stop_sequence"].contains(reason) { throw ProviderError.remoteFailure }
        case .gemini:
            if let feedback = object["promptFeedback"] as? [String: Any], feedback["blockReason"] != nil { throw ProviderError.remoteFailure }
            guard let candidates = object["candidates"] as? [[String: Any]], let candidate = candidates.first else { throw ProviderError.invalidResponse }
            if let reason = candidate["finishReason"] as? String, reason != "STOP" { throw ProviderError.remoteFailure }
            if let value = candidate["content"] {
                guard let content = value as? [String: Any], let parts = content["parts"] as? [[String: Any]] else { throw ProviderError.invalidResponse }
                for part in parts {
                    if let text = part["text"], !(text is String) { throw ProviderError.invalidResponse }
                    if part["functionCall"] != nil { throw ProviderError.invalidResponse }
                }
            }
            if let content = candidate["content"] as? [String: Any], let parts = content["parts"] as? [[String: Any]] {
                for part in parts where part["thought"] as? Bool != true {
                    if let text = part["text"] as? String { result.append(.text(text)) }
                }
            }
            if candidate["finishReason"] as? String == "STOP" { result.append(.finished) }
        case .ollama:
            guard let done = object["done"] as? Bool else { throw ProviderError.invalidResponse }
            if let value = object["message"] {
                guard let message = value as? [String: Any], message["content"] is String else { throw ProviderError.invalidResponse }
                if message["tool_calls"] != nil { throw ProviderError.invalidResponse }
            } else if !done { throw ProviderError.invalidResponse }
            if let message = object["message"] as? [String: Any], let text = message["content"] as? String, !text.isEmpty { result.append(.text(text)) }
            if done {
                if let reason = object["done_reason"] as? String, reason != "stop" { throw ProviderError.remoteFailure }
                result.append(.finished)
            }
        }
        return result
    }
}
