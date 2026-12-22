import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Each provider's request format, streaming format, and model list.
enum Wire {
    enum Part: Equatable { case text(String), truncated, done }

    static func chatRequest(_ provider: ProviderID, key: String, model: String, prompt: Prompt) throws -> URLRequest {
        var body: [String: Any]
        var headers: [String: String]
        let url: URL

        switch provider {
        case .claude:
            url = URL(string: "https://api.anthropic.com/v1/messages")!
            headers = ["x-api-key": key, "anthropic-version": "2026-10-21"]
            body = [
                "model": model, "max_tokens": 32_000, "stream": true, "system": prompt.system,
                "messages": prompt.turns.map { ["role": $0.role.rawValue, "content": $0.text] },
            ]
            // If a safety filter declines, Anthropic retries on another Claude model in the same call.
            if claudeModelsWithFallback.contains(model) {
                headers["anthropic-beta"] = "server-side-fallback-2026-07-01"
                body["fallbacks"] = "default"
            }

        case .chatGPT, .grok:
            url = URL(string: provider == .grok
                ? "https://api.x.ai/v1/chat/completions"
                : "https://api.openai.com/v1/chat/completions")!
            headers = ["Authorization": "Bearer \(key)"]
            body = [
                "model": model, "stream": true, "stream_options": ["include_usage": true],
                "messages": [["role": "system", "content": prompt.system]]
                    + prompt.turns.map { ["role": $0.role.rawValue, "content": $0.text] },
            ]

        case .gemini:
            url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(escaped(model)):streamGenerateContent?alt=sse")!
            headers = ["x-goog-api-key": key]
            body = [
                "systemInstruction": ["parts": [["text": prompt.system]]],
                "contents": prompt.turns.map { turn -> [String: Any] in
                    ["role": turn.role == .user ? "user" : "model", "parts": [["text": turn.text]]]
                },
            ]
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static let claudeModelsWithFallback: Set<String> = [
        "claude-fable-5-2", "claude-fable-5-1", "claude-opus-5-6", "claude-opus-5-5",
        "claude-opus-5", "claude-sonnet-5-6", "claude-sonnet-5-5",
    ]

    private static func escaped(_ model: String) -> String {
        model.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._"))) ?? model
    }

    /// Decodes one line of a streamed response. Every provider sends one JSON object per `data:` line.
    static func decode(line: String, from provider: ProviderID) throws -> [Part] {
        guard line.hasPrefix("data:") else { return [] }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return [.done] }
        guard let json = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { return [] }
        if let error = json["error"], !(error is NSNull) {
            throw ProviderError.api(errorMessage(error) ?? "The service reported an error.")
        }

        switch provider {
        case .claude:
            let delta = json["delta"] as? [String: Any]
            switch json["type"] as? String {
            case "content_block_delta":
                guard delta?["type"] as? String == "text_delta", let text = delta?["text"] as? String else { return [] }
                return [.text(text)]
            case "message_delta":
                switch delta?["stop_reason"] as? String {
                case "refusal": throw ProviderError.declined
                case "max_tokens", "model_context_window_exceeded": return [.truncated]
                default: return []
                }
            case "message_stop": return [.done]
            default: return []
            }

        case .chatGPT, .grok:
            guard let choice = (json["choices"] as? [[String: Any]])?.first else { return [] }
            var parts: [Part] = []
            let delta = choice["delta"] as? [String: Any]
            if let text = (delta?["content"] as? String) ?? (delta?["refusal"] as? String), !text.isEmpty {
                parts.append(.text(text))
            }
            switch choice["finish_reason"] as? String {
            case nil, "": break
            case "content_filter": throw ProviderError.declined
            case "length": parts += [.truncated, .done]
            default: parts.append(.done)
            }
            return parts

        case .gemini:
            if (json["promptFeedback"] as? [String: Any])?["blockReason"] != nil { throw ProviderError.declined }
            guard let candidate = (json["candidates"] as? [[String: Any]])?.first else { return [] }
            let content = (candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            var parts: [Part] = content.compactMap { part in
                // Skip the model's reasoning notes; only the answer belongs in a bubble.
                guard part["thought"] as? Bool != true, let text = part["text"] as? String, !text.isEmpty else { return nil }
                return .text(text)
            }
            switch candidate["finishReason"] as? String {
            case nil: break
            case "STOP": parts.append(.done)
            case "MAX_TOKENS": parts += [.truncated, .done]
            default: throw ProviderError.declined
            }
            return parts
        }
    }

    static func errorMessage(_ error: Any?) -> String? {
        if let text = error as? String { return text }
        return (error as? [String: Any])?["message"] as? String
    }

    static func httpError(status: Int, body: Data) -> ProviderError {
        var json = try? JSONSerialization.jsonObject(with: body)
        if let list = json as? [Any] { json = list.first }
        let message = errorMessage((json as? [String: Any])?["error"]) ?? ""
        // Google reports a bad key as a 400.
        if status == 400, String(decoding: body, as: UTF8.self).contains("API_KEY_INVALID") {
            return .http(status: 401, message: message)
        }
        return .http(status: status, message: message)
    }

    static func modelsRequest(_ provider: ProviderID, key: String) -> URLRequest {
        let address: String, headers: [String: String]
        switch provider {
        case .claude:
            address = "https://api.anthropic.com/v1/models?limit=1000"
            headers = ["x-api-key": key, "anthropic-version": "2026-10-21"]
        case .chatGPT:
            address = "https://api.openai.com/v1/models"
            headers = ["Authorization": "Bearer \(key)"]
        case .grok:
            address = "https://api.x.ai/v1/models"
            headers = ["Authorization": "Bearer \(key)"]
        case .gemini:
            address = "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000"
            headers = ["x-goog-api-key": key]
        }
        var request = URLRequest(url: URL(string: address)!)
        request.timeoutInterval = 30
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }

    /// Chat-capable model IDs, with the preferred ones first.
    static func models(from data: Data, provider: ProviderID) -> [String] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        let ids: [String]
        if provider == .gemini {
            ids = (json["models"] as? [[String: Any]] ?? []).compactMap { model in
                guard (model["supportedGenerationMethods"] as? [String])?.contains("generateContent") == true,
                      let name = model["name"] as? String else { return nil }
                return name.replacingOccurrences(of: "models/", with: "")
            }
        } else {
            ids = (json["data"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        }
        let prefix = [ProviderID.claude: "claude", .chatGPT: "gpt-", .gemini: "gemini", .grok: "grok"][provider]!
        let notChat = ["image", "audio", "tts", "realtime", "transcribe", "embedding", "live", "voice",
                       "video", "imagine", "instruct", "search", "computer-use", "robotics"]
        let usable = Set(ids.filter { id in id.hasPrefix(prefix) && !notChat.contains { id.contains($0) } })
        let first = provider.preferredModels.filter(usable.contains)
        return first + usable.subtracting(first).sorted(by: >)
    }
}
