import Foundation

public enum GeminiContent {
    public struct Failure: LocalizedError {
        public let errorDescription: String?
        init(_ reason: String) { errorDescription = reason }
    }

    static func modelURL(endpoint: URL, model: String, method: String) throws -> URL {
        guard !model.isEmpty, !model.contains("/"), var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw Failure("Invalid Gemini model or endpoint")
        }
        var base = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let range = base.range(of: "/models/") { base = String(base[..<range.lowerBound]) }
        for suffix in ["/openai/chat/completions", "/chat/completions", "/models", "/openai"] where base.hasSuffix(suffix) {
            base.removeLast(suffix.count)
        }
        if base.isEmpty { base = "v1beta" }
        components.path = "/"+base+"/models/"+model+":"+method
        components.queryItems = (components.queryItems ?? []).filter { $0.name != "alt" && $0.name != "key" }
        if method == "streamGenerateContent" { components.queryItems?.append(URLQueryItem(name: "alt", value: "sse")) }
        if components.queryItems?.isEmpty == true { components.queryItems = nil }
        guard let url = components.url else { throw Failure("Invalid Gemini endpoint") }
        return url
    }

    public static func request(endpoint: URL, key: String, model: String, messages: [[String: Any]],
                               tools: [[String: Any]], maxTokens: Int, temperature: Double, topP: Double,
                               thinking: Bool, effort: Int, company: String = "GOOGLE",
                               catalog: ModelCatalogStore = .shared) throws -> URLRequest {
        let url = try modelURL(endpoint: endpoint, model: model, method: "streamGenerateContent")
        var instructions: [[String: String]] = []
        var contents: [[String: Any]] = []
        for message in messages {
            if message["parts"] != nil { contents.append(message); continue }
            guard let role = message["role"] as? String else { throw Failure("Missing message role") }
            if ["system", "developer"].contains(role), let text = message["content"] as? String {
                instructions.append(["text": text])
                continue
            }
            let parts: [[String: Any]]
            if let text = message["content"] as? String { parts = [["text": text]] }
            else if let content = message["content"] as? [[String: Any]] {
                parts = try content.map { part in
                    if part["type"] as? String == "text", let text = part["text"] as? String { return ["text": text] }
                    guard part["type"] as? String == "image_url", let image = part["image_url"] as? [String: Any],
                          let raw = image["url"] as? String, raw.hasPrefix("data:"), let comma = raw.firstIndex(of: ","),
                          raw[..<comma].hasSuffix(";base64") else { throw Failure("Unsupported Gemini message content") }
                    return ["inlineData": ["mimeType": String(raw[..<comma].dropFirst(5).dropLast(7)),
                                           "data": String(raw[raw.index(after: comma)...])]]
                }
            } else { throw Failure("Unsupported Gemini message content") }
            contents.append(["role": role == "assistant" ? "model" : "user", "parts": parts])
        }
        var config: [String: Any] = [:]
        let spec = catalog.entry(company: company, model: model)
        let efforts = catalog.reported(company: company, model: model, endpoint: endpoint, key: key)?.reportedEfforts ?? spec?.efforts
        let limit = catalog.outputLimit(maxTokens, company: company, model: model, endpoint: endpoint, key: key)
        if limit > 0 { config["maxOutputTokens"] = limit }
        if temperature > 0, spec?.temperature != false { config["temperature"] = temperature }
        if topP > 0 { config["topP"] = topP }
        if thinking {
            var thought: [String: Any] = ["includeThoughts": true]
            if (1...3).contains(effort) {
                if model.hasPrefix("gemini-2.5") {
                    let budget = [1024, 8192, 16384][effort - 1]
                    thought["thinkingBudget"] = limit > 0 ? min(limit, budget) :
                        catalog.outputLimit(budget, company: company, model: model, endpoint: endpoint, key: key)
                } else {
                    let requested = efforts == nil && effort == 2 ? "high" : ["low", "medium", "high"][effort - 1]
                    thought["thinkingLevel"] = ModelSpec.effort(requested, supported: efforts)?.uppercased()
                }
            }
            config["thinkingConfig"] = thought
        }
        var body: [String: Any] = ["contents": contents, "generationConfig": config]
        if !instructions.isEmpty { body["systemInstruction"] = ["parts": instructions] }
        if !tools.isEmpty {
            let functions = try tools.map { tool -> [String: Any] in
                guard let fn = tool["function"] as? [String: Any], let name = fn["name"] as? String,
                      let schema = fn["parameters"] as? [String: Any] else { throw Failure("Invalid Gemini tool schema") }
                return ["name": name, "description": fn["description"] as? String ?? "", "parametersJsonSchema": schema]
            }
            body["tools"] = [["functionDeclarations": functions]]
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
}

public struct GeminiContentStream {
    public private(set) var parts: [[String: Any]] = []
    public private(set) var completed = false
    private var calls: [[String: Any]] = []
    private var providerIDs: [String: String] = [:]
    public init() {}

    public func result(id: String, name: String, output: String, isError: Bool = false) -> [String: Any] {
        var response: [String: Any] = ["name": name, "response": [isError ? "error" : "output": output]]
        if let providerID = providerIDs[id] { response["id"] = providerID }
        return ["functionResponse": response]
    }

    public mutating func consume(_ event: [String: Any]) throws -> (delta: [String: Any], finish: String?)? {
        if let error = event["error"] as? [String: Any] { throw GeminiContent.Failure(error["message"] as? String ?? "Gemini request failed") }
        if let feedback = event["promptFeedback"] as? [String: Any], let reason = feedback["blockReason"] as? String {
            throw GeminiContent.Failure("Gemini blocked the prompt: "+reason)
        }
        guard !completed, let candidate = (event["candidates"] as? [[String: Any]])?.first else { return nil }
        let content = candidate["content"] as? [String: Any]
        var text = "", thinking = ""
        for part in content?["parts"] as? [[String: Any]] ?? [] {
            let index = parts.count
            parts.append(part)
            if let fragment = part["text"] as? String {
                if part["thought"] as? Bool == true { thinking += fragment } else { text += fragment }
            }
            if let raw = part["functionCall"] {
                guard let fn = raw as? [String: Any], let name = fn["name"] as? String, !name.isEmpty,
                      let arguments = (fn["args"] ?? [:]) as? [String: Any] else {
                    throw GeminiContent.Failure("Invalid Gemini function call")
                }
                let id = "gemini-part-\(index)"
                providerIDs[id] = fn["id"] as? String
                let args = try JSONSerialization.data(withJSONObject: arguments)
                calls.append(["index": index, "type": "function", "id": id,
                              "function": ["name": name, "arguments": String(decoding: args, as: UTF8.self)]])
            }
        }
        var delta: [String: Any] = [:]
        if !text.isEmpty { delta["content"] = text }
        if !thinking.isEmpty { delta["reasoning_content"] = thinking }
        guard let reason = candidate["finishReason"] as? String else { return (delta, nil) }
        completed = true
        switch reason {
        case "STOP":
            if !calls.isEmpty { delta["tool_calls"] = calls }
            return (delta, calls.isEmpty ? "stop" : "tool_calls")
        case "MAX_TOKENS": return (delta, "length")
        case "SAFETY", "BLOCKLIST", "PROHIBITED_CONTENT", "RECITATION": return (delta, "sensitive")
        default: throw GeminiContent.Failure("Gemini stopped: "+reason)
        }
    }
}
