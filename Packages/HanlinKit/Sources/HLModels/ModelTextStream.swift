import Foundation
import HLFoundation

/// Text-only operations (translation, editing and summarization) use the selected model's wire protocol.
public enum ModelTextStream {
    public static func request(format: ModelWireFormat, endpoint: URL, key: String, company: String,
                               model: String, messages: [[String: Any]], temperature: Double,
                               catalog: ModelCatalogStore = .shared) throws -> URLRequest {
        switch format {
        case .chat:
            return try chatRequest(endpoint: endpoint, key: key, company: company, model: model, messages: messages,
                                   temperature: temperature, catalog: catalog, stream: true, disableReasoning: false)
        case .responses:
            return try OpenAIResponses.request(endpoint: endpoint, key: key, model: model, messages: messages,
                tools: [], maxTokens: 0, temperature: temperature, topP: 0, reasoning: false, effort: 0, company: company, catalog: catalog)
        case .anthropic:
            return try AnthropicMessages.request(endpoint: endpoint, key: key, model: model, messages: messages,
                tools: [], maxTokens: 0, temperature: temperature, topP: 0, thinking: false, effort: 0, company: company, catalog: catalog)
        case .gemini:
            return try GeminiContent.request(endpoint: endpoint, key: key, model: model, messages: messages,
                tools: [], maxTokens: 0, temperature: temperature, topP: 0, thinking: false, effort: 0, company: company, catalog: catalog)
        }
    }

    private static func chatRequest(endpoint: URL, key: String, company: String, model: String, messages: [[String: Any]],
                                    temperature: Double, catalog: ModelCatalogStore, stream: Bool, disableReasoning: Bool) throws -> URLRequest {
        var body: [String: Any] = ["model": model, "messages": messages, "stream": stream]
        let profile = ProviderProfile(company: company, model: model, catalog: catalog)
        profile.configureChatOutput(&body)
        if temperature > 0, profile.allowsTemperature {
            body["temperature"] = temperature
        }
        if disableReasoning {
            var history = messages
            try profile.applyReasoningToggle(to: &body, ifThink: false, finalFormattedMessages: &history)
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// Unary Chat endpoints remain usable for background text operations. Other formats
    /// reuse their native stream decoders and deliver the text only after a complete turn.
    public static func complete(format: ModelWireFormat, endpoint: URL, key: String, company: String, model: String,
                                messages: [[String: Any]], temperature: Double, disableReasoning: Bool,
                                session: URLSession = .shared) async throws -> String {
        if format == .chat {
            let request = try chatRequest(endpoint: endpoint, key: key, company: company, model: model, messages: messages,
                                          temperature: temperature, catalog: .shared, stream: false, disableReasoning: disableReasoning)
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if !(200..<300).contains(http.statusCode) || object?["error"] is [String: Any] {
                let message = (object?["error"] as? [String: Any])?["message"] as? String ?? object?["message"] as? String
                throw NSError(domain: "ModelTextStream", code: http.statusCode,
                              userInfo: [NSLocalizedDescriptionKey: ["HTTP " + String(http.statusCode), message].compactMap { $0 }.joined(separator: " · ")])
            }
            guard let choice = (object?["choices"] as? [[String: Any]])?.first,
                  let message = choice["message"] as? [String: Any], let text = message["content"] as? String, !text.isEmpty
            else { throw URLError(.cannotParseResponse) }
            if let reason = choice["finish_reason"] as? String, reason != "stop" {
                throw NSError(domain: "ModelTextStream", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
            }
            return text
        }
        let request = try request(format: format, endpoint: endpoint, key: key, company: company, model: model,
                                  messages: messages, temperature: temperature)
        var text = ""
        for try await fragment in stream(request: request, format: format, session: session) { text += fragment }
        try Task.checkCancellation()
        return text
    }

    public static func stream(request: URLRequest, format: ModelWireFormat, session: URLSession = .shared) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                    guard (200..<300).contains(http.statusCode) else {
                        throw NSError(domain: "ModelTextStream", code: http.statusCode,
                                      userInfo: [NSLocalizedDescriptionKey: "HTTP " + String(http.statusCode)])
                    }
                    try await read(bytes: bytes, format: format) { continuation.yield($0) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func read<Bytes: AsyncSequence>(bytes: Bytes, format: ModelWireFormat, onText: (String) -> Void) async throws where Bytes.Element == UInt8 {
        var decoder = ModelWireStream(format: format)
        var hasText = false
        for try await event in SSEEvents(bytes) {
            try Task.checkCancellation()
            if event.endsModelStream { break }
            guard let object = try event.modelPayload(format: format) else { continue }
            guard let decoded = try decoder.consume(object) else { continue }
            if let text = decoded.delta["content"] as? String, !text.isEmpty {
                hasText = true
                onText(text)
            }
            if let finish = decoded.finish, finish != "stop" {
                throw NSError(domain: "ModelTextStream", code: 1, userInfo: [NSLocalizedDescriptionKey: finish])
            }
        }
        try decoder.verifyCompletion()
        guard hasText else { throw URLError(.zeroByteResource) }
    }
}
