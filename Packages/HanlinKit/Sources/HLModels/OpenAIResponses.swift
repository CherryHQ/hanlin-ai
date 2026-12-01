import Foundation

/// Stateless Responses requests keep tool turns replayable without server-side history.
public enum OpenAIResponses {
    public struct Failure: LocalizedError {
        public let errorDescription: String?
        init(_ reason: String) { errorDescription = reason }
    }

    public static func request(endpoint: URL, key: String, model: String, messages: [[String: Any]],
                               tools: [[String: Any]], maxTokens: Int, temperature: Double,
                               topP: Double, reasoning: Bool, effort: Int, company: String = "OPENAI",
                               catalog: ModelCatalogStore = .shared) throws -> URLRequest {
        let deepSeek = company.uppercased() == "DEEPSEEK"
        let miMo = company.uppercased() == "MIMO" && ["mimo-v2.6-flash", "mimo-v2.6-pro", "mimo-v2.6-pro-ultraspeed"].contains(model)
        let miniMax = MiniMaxModelRules(company: company, model: model)
        let kimi = KimiModelRules(company: company, model: model)
        if endpoint.host?.lowercased() == "api.moonshot.cn", kimi == .k26 || kimi == .k27 {
            throw Failure("Use Chat Completions for this Kimi K2 model.")
        }
        var url = endpoint
        if url.path.hasSuffix("/chat/completions") {
            url = url.deletingLastPathComponent().deletingLastPathComponent()
        }
        if !url.path.hasSuffix("/responses") { url.appendPathComponent("responses") }
        if deepSeek, endpoint.host?.lowercased() == "api.deepseek.com",
           var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.path = "/responses"
            if let native = parts.url { url = native }
        }
        let input = try messages.map { message -> [String: Any] in
            // Items returned from a previous response include signed or encrypted data.
            if message["type"] != nil { return message }
            guard let role = message["role"] as? String else { throw Failure("Missing Responses message role") }
            if let text = message["content"] as? String { return ["role": role, "content": text] }
            guard let parts = message["content"] as? [[String: Any]] else { throw Failure("Unsupported message content") }
            let content = try parts.map { part -> [String: Any] in
                switch part["type"] as? String {
                case "text":
                    guard let text = part["text"] as? String else { throw Failure("Missing text") }
                    return ["type": "input_text", "text": text]
                case "image_url":
                    guard let image = part["image_url"] as? [String: Any], let url = image["url"] as? String else {
                        throw Failure("Missing image URL")
                    }
                    return ["type": "input_image", "image_url": url, "detail": image["detail"] as? String ?? "auto"]
                default: throw Failure("Unsupported content part")
                }
            }
            return ["role": role, "content": content]
        }
        var body: [String: Any] = ["model": model, "input": input, "stream": true]
        if !miMo && !deepSeek && kimi == nil && miniMax == nil {
            body["store"] = false
            body["include"] = ["reasoning.encrypted_content"]
        }
        let spec = catalog.entry(company: company, model: model)
        let efforts = catalog.reported(company: company, model: model, endpoint: endpoint, key: key)?.reportedEfforts ?? spec?.efforts
        if maxTokens > 0 { body["max_output_tokens"] = catalog.outputLimit(maxTokens, company: company, model: model, endpoint: endpoint, key: key) }
        if deepSeek {
            let level = reasoning ? ModelSpec.lowHighMaxEffort(effort, supported: efforts) : "none"
            if let level { body["reasoning"] = ["effort": level] }
        }
        if kimi == .k3, let level = ModelSpec.lowHighMaxEffort(effort, supported: efforts) {
            body["reasoning"] = ["effort": level]
        }
        if let miniMax {
            let value = miniMax == .flash ? miniMax.effort(effort) : (reasoning ? "high" : "none")
            if let value { body["reasoning"] = ["effort": value] }
        }
        if miMo { body["reasoning"] = ["effort": reasoning ? "medium" : "none"] }
        if reasoning && !miMo && !deepSeek && kimi != .k3 && miniMax == nil {
            let levels = ["low", "medium", "high"]
            let requested = (1...3).contains(effort) ? levels[effort - 1] : "medium"
            var options = ["summary": "auto"]
            options["effort"] = ModelSpec.effort(requested, supported: efforts)
            body["reasoning"] = options
        } else if !reasoning && kimi == nil && miniMax == nil && spec?.temperature != false {
            if temperature > 0 { body["temperature"] = temperature }
            if topP > 0 { body["top_p"] = topP }
        }
        if !tools.isEmpty {
            body["tools"] = try tools.map { wrapper -> [String: Any] in
                guard var definition = wrapper["function"] as? [String: Any] else { throw Failure("Invalid function tool") }
                definition["type"] = "function"
                definition["strict"] = false
                return definition
            }
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
}

public struct OpenAIResponseStream {
    public private(set) var output: [[String: Any]] = []
    public private(set) var completed = false
    public init() {}

    public mutating func consume(_ event: [String: Any]) throws -> (delta: [String: Any], finish: String?)? {
        let response = event["response"] as? [String: Any]
        switch event["type"] as? String {
        case "response.output_text.delta", "response.refusal.delta":
            return (["content": event["delta"] as? String ?? ""], nil)
        case "response.reasoning_summary_text.delta", "response.reasoning_text.delta":
            return (["reasoning_content": event["delta"] as? String ?? ""], nil)
        case "response.failed", "error":
            let error = response?["error"] as? [String: Any]
            throw OpenAIResponses.Failure(error?["message"] as? String ?? event["message"] as? String ?? "Responses request failed")
        case "response.incomplete":
            completed = true
            let details = response?["incomplete_details"] as? [String: Any]
            return ([:], details?["reason"] as? String == "content_filter" ? "sensitive" : "length")
        case "response.completed":
            guard !completed, let items = response?["output"] as? [[String: Any]] else {
                throw OpenAIResponses.Failure("Missing completed response output")
            }
            // Only the completed response authorizes execution. Partial function calls can be truncated.
            var calls: [[String: Any]] = []
            for (index, item) in items.enumerated() where item["type"] as? String == "function_call" {
                guard let id = item["call_id"] as? String, let name = item["name"] as? String,
                      let arguments = item["arguments"] as? String else { throw OpenAIResponses.Failure("Incomplete function call") }
                calls.append(["index": index, "type": "function", "id": id, "function": ["name": name, "arguments": arguments]])
            }
            output = items
            completed = true
            return calls.isEmpty ? ([:], "stop") : (["tool_calls": calls], "tool_calls")
        default: return nil
        }
    }
}
