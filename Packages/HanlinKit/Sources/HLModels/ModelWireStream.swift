import Foundation
import HLFoundation

extension SSEParser.Event {
    public var endsModelStream: Bool { name != "error" && data == "[DONE]" }

    public func modelPayload(format: ModelWireFormat) throws -> [String: Any]? {
        if name == "error" {
            let value = try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any]
            let message = (value?["error"] as? [String: Any])?["message"] as? String ?? value?["message"] as? String
            throw NSError(domain: "ModelStream", code: 1, userInfo: [
                NSLocalizedDescriptionKey: message ?? (data.isEmpty ? "Model stream error" : data)
            ])
        }
        guard !data.isEmpty, name != "ping" else { return nil }
        guard var object = try JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        if object["type"] == nil, name != "message", format == .responses || format == .anthropic {
            object["type"] = name
        }
        return object
    }
}

/// Decodes one inference round and retains the native state needed for the next turn.
public struct ModelWireStream {
    public let format: ModelWireFormat
    public private(set) var anthropic = AnthropicMessageStream()
    public private(set) var responses = OpenAIResponseStream()
    public private(set) var gemini = GeminiContentStream()
    public private(set) var completed = false
    public private(set) var usage = ModelTokenUsage()
    private var lastReportedUsage = ModelTokenUsage()
    private var refused = false
    private var finishReason: String?
    private struct ChatReplay {
        var text = ""
        var reasoning: String?
        var details: [[String: Any]] = []
    }
    private var chat: ChatReplay?

    public struct ToolResult {
        let call: StreamedToolCalls.Call
        let output: String
        let isError: Bool
        public init(call: StreamedToolCalls.Call, output: String, isError: Bool = false) {
            self.isError = isError
            self.call = call
            self.output = output
        }
    }

    public init(format: ModelWireFormat, captureReplay: Bool = false) {
        self.format = format
        if captureReplay && format == .chat { chat = ChatReplay() }
    }

    public mutating func consume(_ object: [String: Any]) throws -> (delta: [String: Any], finish: String?)? {
        if let error = object["error"], !(error is NSNull) {
            let message = (error as? [String: Any])?["message"] as? String ?? error as? String
            throw NSError(domain: "ModelStream", code: 1, userInfo: [NSLocalizedDescriptionKey: message ?? "Model stream error"])
        }
        usage.update(from: object, format: format)
        guard !completed else { return nil }
        let event: (delta: [String: Any], finish: String?)?
        switch format {
        case .chat:
            guard let choices = object["choices"] as? [[String: Any]],
                  let choice = choices.first(where: { ($0["index"] as? Int ?? 0) == 0 }) else { return nil }
            let reason = choice["finish_reason"] as? String
            if reason == "error" { throw URLError(.badServerResponse) }
            var delta = choice["delta"] as? [String: Any]
            if let refusal = delta?["refusal"] as? String, !refusal.isEmpty {
                refused = true
                if delta?["content"] == nil { delta?["content"] = refusal }
            }
            if chat != nil, let delta {
                if let text = delta["content"] as? String { chat?.text += text }
                if let reasoning = delta["reasoning_content"] as? String {
                    if chat?.reasoning == nil { chat?.reasoning = "" }
                    chat?.reasoning?.append(reasoning)
                }
                if let details = delta["reasoning_details"] as? [[String: Any]] { chat?.details.append(contentsOf: details) }
            }
            guard delta != nil || reason != nil else { return nil }
            event = (delta ?? [:], reason == "content_filter" ? "sensitive" : reason)
        case .responses:
            if object["type"] as? String == "response.refusal.delta" { refused = true }
            event = try responses.consume(object)
        case .anthropic: event = try anthropic.consume(object)
        case .gemini: event = try gemini.consume(object)
        }
        if let event, let reason = event.finish, !reason.isEmpty {
            completed = true
            finishReason = refused && reason == "stop" ? "sensitive" : reason
            if refused && reason == "stop" { return (event.delta, "sensitive") }
        }
        return event
    }

    public mutating func takeUsageEvent() -> ModelStreamEvent? {
        guard usage != lastReportedUsage else { return nil }
        lastReportedUsage = usage
        return .usage(usage)
    }

    /// Chat can report usage after its finish_reason, in an event with no choices.
    public mutating func readChatTrailer<Iterator: AsyncIteratorProtocol>(_ iterator: inout Iterator) async throws
        where Iterator.Element == SSEParser.Event {
        guard format == .chat, completed else { throw URLError(.cannotParseResponse) }
        while let event = try await iterator.next() {
            try Task.checkCancellation()
            if event.endsModelStream { break }
            if let object = try event.modelPayload(format: format) { _ = try consume(object) }
        }
    }

    /// Constructs the exact provider history used both for immediate continuation and local replay.
    public func replayMessages(results: [ToolResult] = []) throws -> [[String: Any]] {
        try verifyCompletion()
        guard results.isEmpty ? finishReason == "stop" : finishReason == "tool_calls" else {
            throw URLError(.cannotParseResponse)
        }
        switch format {
        case .chat:
            guard let chat else { throw URLError(.cannotParseResponse) }
            if results.isEmpty && chat.reasoning == nil && chat.details.isEmpty { return [] }
            var assistant: [String: Any] = ["role": "assistant", "content": chat.text]
            assistant["reasoning_content"] = chat.reasoning
            if !chat.details.isEmpty { assistant["reasoning_details"] = chat.details }
            if !results.isEmpty { assistant["tool_calls"] = results.map { $0.call.chatMessageItem } }
            return [assistant] + results.map { ["role": "tool", "tool_call_id": $0.call.id, "content": $0.output] }
        case .responses:
            return responses.output + results.map { ["type": "function_call_output", "call_id": $0.call.id, "output": $0.output] }
        case .anthropic:
            var items: [[String: Any]] = [["role": "assistant", "content": anthropic.assistantBlocks]]
            if !results.isEmpty {
                items.append(["role": "user", "content": results.map { result in
                    var block: [String: Any] = ["type": "tool_result", "tool_use_id": result.call.id, "content": result.output]
                    if result.isError { block["is_error"] = true }
                    return block
                }])
            }
            return items
        case .gemini:
            var items: [[String: Any]] = [["role": "model", "parts": gemini.parts]]
            if !results.isEmpty {
                items.append(["role": "user", "parts": results.map { gemini.result(id: $0.call.id, name: $0.call.name, output: $0.output, isError: $0.isError) }])
            }
            return items
        }
    }

    public func verifyCompletion() throws {
        guard completed else { throw URLError(.networkConnectionLost) }
    }
}
