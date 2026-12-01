import Foundation
import HLFoundation

public enum ModelWireFormat: Sendable { case chat, responses, anthropic, gemini }

public enum ChatProbeKind: Sendable { case text, vision, reasoningOn, reasoningOff, tool, audio }

/// Collect evidence from the same wire events that drive a real conversation.
public struct ChatProbeEvidence {
    public private(set) var text = ""
    public private(set) var reasoning = false
    private var audio = StreamedAudio()
    private var finish: String?
    private var calls = StreamedToolCalls()
    private var stream: ModelWireStream

    public init(format: ModelWireFormat) { stream = ModelWireStream(format: format) }

    public mutating func consume(_ object: [String: Any]) throws {
        let event = try stream.consume(object)
        if stream.responses.output.contains(where: { $0["type"] as? String == "reasoning" && !(($0["encrypted_content"] as? String) ?? "").isEmpty }) {
            reasoning = true
        }
        if stream.format == .anthropic, object["type"] as? String == "content_block_start",
           let block = object["content_block"] as? [String: Any],
           ["thinking", "redacted_thinking"].contains(block["type"] as? String) { reasoning = true }
        if (stream.usage.reasoning ?? 0) > 0 { reasoning = true }
        guard let event else { return }
        if let fragment = (event.delta["audio"] as? [String: Any])?["data"] as? String {
            try audio.append(fragment)
        }
        if let fragment = event.delta["content"] as? String { text += fragment }
        if ["reasoning_content", "reasoning", "thinking"].contains(where: { !(event.delta[$0] as? String ?? "").isEmpty }) ||
            !(event.delta["reasoning_details"] as? [[String: Any]] ?? []).isEmpty ||
            text.contains("<think>") { reasoning = true }
        for call in event.delta["tool_calls"] as? [[String: Any]] ?? [] { _ = try calls.append(call) }
        if let stop = event.finish { finish = stop }
    }

    public func confirms(_ kind: ChatProbeKind) -> Bool {
        guard let finish, ["stop","length","tool_calls"].contains(finish) else { return false }
        let visibleText = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        switch kind {
        case .audio: return (try? audio.waveFile()) != nil
        case .text: return visibleText
        case .vision:
            let normalized = text.uppercased().filter { !$0.isWhitespace && $0 != "-" && $0 != "_" }
            return normalized.contains("AIHLY")
        case .reasoningOn: return reasoning
        case .reasoningOff: return finish == "stop" && visibleText && !reasoning
        case .tool: return finish == "tool_calls" && (try? calls.completed(allowed: ["get_current_time"])) != nil
        }
    }
}

public struct ChatCapabilityProbe {
    public let format: ModelWireFormat
    public let company: String
    public let endpoint: URL
    public let model: String
    private let key: String

    public init(format: ModelWireFormat, company: String, endpoint: URL, model: String, key: String) {
        self.format = format
        self.company = company
        self.endpoint = endpoint
        self.model = model
        self.key = key
    }

    public func request(for kind: ChatProbeKind, messages: [[String: Any]], tools: [[String: Any]] = []) throws -> URLRequest {
        if kind == .audio && format != .chat { throw URLError(.unsupportedURL) }
        let thinking = kind == .reasoningOn
        let limit = thinking ? 2048 : 256
        switch format {
        case .responses:
            return try OpenAIResponses.request(endpoint: endpoint, key: key, model: model, messages: messages,
                tools: tools, maxTokens: limit, temperature: 0, topP: 0, reasoning: thinking, effort: 1, company: company)
        case .anthropic:
            return try AnthropicMessages.request(endpoint: endpoint, key: key, model: model, messages: messages,
                tools: tools, maxTokens: limit, temperature: 0, topP: 0, thinking: thinking, effort: 1, company: company)
        case .gemini:
            return try GeminiContent.request(endpoint: endpoint, key: key, model: model, messages: messages,
                tools: tools, maxTokens: limit, temperature: 0, topP: 0, thinking: thinking, effort: 1, company: company)
        case .chat:
            var body: [String: Any] = ["model": model, "messages": messages, "stream": true]
            let profile = ProviderProfile(company: company, model: model)
            profile.configureChatOutput(&body)
            body[profile.tokenLimitField] = ModelCatalogStore.shared.outputLimit(limit, company: company, model: model, endpoint: endpoint, key: key)
            if kind == .audio { profile.applyAudio(to: &body) }
            if !tools.isEmpty { body["tools"] = tools }
            if thinking || kind == .reasoningOff {
                var history = messages
                try profile.applyReasoningToggle(to: &body, ifThink: thinking, finalFormattedMessages: &history)
                body["messages"] = history
            }
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("Bearer "+key, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            return request
        }
    }

    public func run(_ kind: ChatProbeKind, messages: [[String: Any]], tools: [[String: Any]] = []) async throws -> Bool {
        var request = try request(for: kind, messages: messages, tools: tools)
        request.timeoutInterval = 60
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "ModelProbe", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
        }
        return try await confirmsResponse(kind, bytes: bytes)
    }

    public func confirmsResponse<Bytes: AsyncSequence>(_ kind: ChatProbeKind, bytes: Bytes) async throws -> Bool where Bytes.Element == UInt8 {
        var evidence = ChatProbeEvidence(format: format)
        for try await event in SSEEvents(bytes) {
            if event.endsModelStream { break }
            guard let object = try event.modelPayload(format: format) else { continue }
            try evidence.consume(object)
        }
        return evidence.confirms(kind)
    }
}
