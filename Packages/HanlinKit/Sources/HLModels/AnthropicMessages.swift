import Foundation

/// Adapts the app's conversation and JSON tool schemas to Anthropic Messages.
public enum AnthropicMessages {
    public struct InvalidMessage: LocalizedError {
        public let errorDescription: String?
        init(_ description: String) { errorDescription = description }
    }

    public static func request(endpoint: URL, key: String, model: String,
                               messages: [[String: Any]], tools: [[String: Any]],
                               maxTokens: Int, temperature: Double, topP: Double,
                               thinking: Bool, effort: Int, company: String = "ANTHROPIC",
                               catalog: ModelCatalogStore = .shared) throws -> URLRequest {
        let deepSeek = company.uppercased() == "DEEPSEEK"
        let step = StepModelRules(company: company, model: model)
        let miniMax = MiniMaxModelRules(company: company, model: model)
        let kimi = KimiModelRules(company: company, model: model)
        var url = endpoint
        if endpoint.path.hasSuffix("/chat/completions") {
            url = endpoint.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("messages")
        } else if !endpoint.path.hasSuffix("/messages") {
            if !endpoint.path.hasSuffix("/v1") { url.appendPathComponent("v1") }
            url.appendPathComponent("messages")
        }
        let officialDeepSeek = deepSeek && endpoint.host?.lowercased() == "api.deepseek.com"
        let officialQianfan = company.uppercased() == "WENXIN" && endpoint.host?.lowercased() == "qianfan.baidubce.com"
        let officialKimi = company.uppercased() == "KIMI" && endpoint.host?.lowercased() == "api.moonshot.cn"
        let officialStep = company.uppercased() == "STEP" && endpoint.host?.lowercased() == "api.stepfun.com"
        if officialKimi, kimi == .k26 || kimi == .k27 {
            throw InvalidMessage("Use Chat Completions for this Kimi K2 model.")
        }
        let officialMiniMax = ["MINIMAX", "MINIMAX_MPLAN"].contains(company.uppercased()) && endpoint.host?.lowercased() == "api.minimax.cn"
        if officialDeepSeek || officialQianfan || officialKimi || officialMiniMax,
           var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.path = "/anthropic/v1/messages"
            if let native = parts.url { url = native }
        }
        var history: [[String: Any]] = []
        var system: [String] = []
        for message in messages {
            guard let role = message["role"] as? String else { throw InvalidMessage("Missing message role") }
            if ["system", "developer"].contains(role), let text = message["content"] as? String {
                system.append(text)
                continue
            }
            guard role == "user" || role == "assistant" else { throw InvalidMessage("Unsupported message role: \(role)") }
            if let text = message["content"] as? String {
                if !text.isEmpty { history.append(["role": role, "content": text]) }
            } else if let parts = message["content"] as? [[String: Any]] {
                let blocks = try parts.map { part -> [String: Any] in
                    guard part["type"] as? String == "image_url" else { return part }
                    guard let image = part["image_url"] as? [String: Any], let raw = image["url"] as? String,
                          raw.hasPrefix("data:"), let comma = raw.firstIndex(of: ","),
                          raw[..<comma].hasSuffix(";base64") else { throw InvalidMessage("Invalid inline image") }
                    return ["type": "image", "source": ["type": "base64",
                            "media_type": String(raw[..<comma].dropFirst(5).dropLast(7)),
                            "data": String(raw[raw.index(after: comma)...])]]
                }
                history.append(["role": role, "content": blocks])
            } else { throw InvalidMessage("Unsupported message content") }
        }
        let spec = catalog.entry(company: company, model: model)
        let efforts = catalog.reported(company: company, model: model, endpoint: endpoint, key: key)?.reportedEfforts ?? spec?.efforts
        let requested = maxTokens > 0 ? maxTokens : 4096
        let limit = catalog.outputLimit(requested, company: company, model: model, endpoint: endpoint, key: key)
        var body: [String: Any] = ["model": model, "messages": history, "max_tokens": limit, "stream": true]
        if !system.isEmpty { body["system"] = system.joined(separator: "\n\n") }
        if !tools.isEmpty {
            body["tools"] = try tools.map { definition -> [String: Any] in
                guard let fn = definition["function"] as? [String: Any], let name = fn["name"] as? String,
                      let schema = fn["parameters"] as? [String: Any] else { throw InvalidMessage("Invalid tool schema") }
                return ["name": name, "description": fn["description"] as? String ?? "", "input_schema": schema]
            }
        }
        let sampling = spec?.temperature != false && kimi == nil && miniMax == nil
        if deepSeek {
            body["thinking"] = ["type": thinking ? "enabled" : "disabled"]
            if thinking, let level = ModelSpec.lowHighMaxEffort(effort, supported: efforts) {
                body["output_config"] = ["effort": level]
            }
        }
        if kimi == .k3, let level = ModelSpec.lowHighMaxEffort(effort, supported: efforts) {
            body["output_config"] = ["effort": level]
        }
        if let miniMax {
            body["thinking"] = ["type": thinking || miniMax == .flash ? "adaptive" : "disabled"]
            if let value = miniMax.effort(effort) { body["output_config"] = ["effort": value] }
        }
        if let step, let value = step.effort(effort) {
            body["output_config"] = ["effort": value]
        }
        if thinking && !deepSeek && kimi != .k3 && miniMax == nil && step == nil {
            let adaptive = !["claude-3", "claude-sonnet-4-5", "claude-haiku-4-5", "claude-opus-4-5",
                              "claude-sonnet-4-2025", "claude-opus-4-2025", "claude-opus-4-1"].contains { model.hasPrefix($0) }
            if adaptive {
                body["thinking"] = ["type": "adaptive"]
                if (1...3).contains(effort),
                   let value = ModelSpec.effort(["low", "medium", "high"][effort - 1], supported: efforts) {
                    body["output_config"] = ["effort": value]
                }
            } else {
                guard limit > 1024 else { throw InvalidMessage("Extended thinking requires max_tokens above 1024") }
                let requested = effort == 3 ? 16384 : effort == 2 ? 8192 : 1024
                body["thinking"] = ["type": "enabled", "budget_tokens": min(requested, limit - 1)]
            }
        } else if !thinking && sampling && temperature > 0 {
            body["temperature"] = min(temperature, deepSeek ? 2 : 1)
        } else if !thinking && sampling && topP > 0 {
            body["top_p"] = topP
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        if officialKimi || officialMiniMax || officialStep { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        else { request.setValue(key, forHTTPHeaderField: "x-api-key") }
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
}

/// Retains signed blocks in wire order for the immediately following tool turn.
public struct AnthropicMessageStream {
    public private(set) var assistantBlocks: [[String: Any]] = []
    public private(set) var completed = false
    private var open: Set<Int> = []
    private var arguments: [Int: String] = [:]
    private var stopReason: String?
    public init() {}

    public mutating func consume(_ event: [String: Any]) throws -> (delta: [String: Any], finish: String?)? {
        let index = event["index"] as? Int ?? -1
        switch event["type"] as? String {
        case "error":
            let error = event["error"] as? [String: Any]
            throw AnthropicMessages.InvalidMessage(error?["message"] as? String ?? "Anthropic stream error")
        case "content_block_start":
            guard index == assistantBlocks.count, let block = event["content_block"] as? [String: Any] else {
                throw AnthropicMessages.InvalidMessage("Unexpected content block index")
            }
            assistantBlocks.append(block)
            open.insert(index)
            if block["type"] as? String == "tool_use", let id = block["id"] as? String, let name = block["name"] as? String {
                arguments[index] = ""
                return (["tool_calls": [["index": index, "id": id, "type": "function", "function": ["name": name]]]], nil)
            }
        case "content_block_delta":
            guard open.contains(index), let delta = event["delta"] as? [String: Any] else {
                throw AnthropicMessages.InvalidMessage("Delta outside an open content block")
            }
            switch delta["type"] as? String {
            case "text_delta", "thinking_delta", "signature_delta":
                let key = String((delta["type"] as? String ?? "").dropLast(6))
                let fragment = delta[key] as? String ?? ""
                assistantBlocks[index][key] = (assistantBlocks[index][key] as? String ?? "") + fragment
                if key == "text" { return (["content": fragment], nil) }
                if key == "thinking" { return (["reasoning_content": fragment], nil) }
            case "input_json_delta":
                arguments[index, default: ""] += delta["partial_json"] as? String ?? ""
            default: break
            }
        case "content_block_stop":
            guard open.remove(index) != nil else { throw AnthropicMessages.InvalidMessage("Unexpected block end") }
            if let raw = arguments.removeValue(forKey: index) {
                let json: Data
                if raw.isEmpty { json = try JSONSerialization.data(withJSONObject: assistantBlocks[index]["input"] ?? [:]) }
                else { json = Data(raw.utf8) }
                // Messages history requires an object. Forward the original bytes to batch validation.
                assistantBlocks[index]["input"] = (try? JSONSerialization.jsonObject(with: json) as? [String: Any]) ?? [:]
                return (["tool_calls": [["index": index, "function": ["arguments": String(decoding: json, as: UTF8.self)]]]], nil)
            }
        case "message_delta":
            stopReason = (event["delta"] as? [String: Any])?["stop_reason"] as? String
        case "message_stop":
            guard !completed, open.isEmpty, let stopReason else { throw AnthropicMessages.InvalidMessage("Incomplete Anthropic message") }
            completed = true
            switch stopReason {
            case "tool_use": return ([:], "tool_calls")
            case "max_tokens", "model_context_window_exceeded": return ([:], "length")
            case "end_turn", "stop_sequence": return ([:], "stop")
            case "refusal": return ([:], "sensitive")
            default: throw AnthropicMessages.InvalidMessage("Anthropic stopped: " + stopReason)
            }
        default: break
        }
        return nil
    }
}
