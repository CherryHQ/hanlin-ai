import Foundation

/// Executes Python through the selected OpenAI account's hosted interpreter.
public enum HostedPython {
    public enum Failure: LocalizedError {
        case unsupported, missingKey, incomplete, differentCode, server(Int, String)

        public var errorDescription: String? {
            switch self {
            case .unsupported: "Python execution requires an OpenAI endpoint and a model supporting Code Interpreter."
            case .missingKey: "The selected provider has no API key."
            case .incomplete: "The interpreter did not return a completed execution result."
            case .differentCode: "The interpreter ran different code. Its output was discarded."
            case let .server(status, message): "Code Interpreter (HTTP \(status)): \(message)"
            }
        }
    }

    public struct Result: Equatable, Sendable {
        public let output: String
        public let hasError: Bool
    }

    public static func execute(code: String, model: String, endpoint: String, key: String) async throws -> Result {
        guard let url = URL(string: endpoint), url.scheme == "https", url.host == "api.openai.com",
              url.port == nil || url.port == 443, url.user == nil, url.password == nil,
              ["/v1/chat/completions", "/v1/responses"].contains(url.path) else { throw Failure.unsupported }
        guard !key.isEmpty else { throw Failure.missingKey }
        // Build the canonical URL explicitly for both supported endpoint paths.
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let tool: [String: Any] = ["type": "code_interpreter", "container": ["type": "auto"]]
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "store": false, "tools": [tool], "tool_choice": "required",
            "max_tool_calls": 1, "include": ["code_interpreter_call.outputs"],
            "instructions": "Pass the exact user input verbatim to the Python code interpreter once. Do not edit it.",
            "input": code
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let message = (body?["error"] as? [String: Any])?["message"] as? String
            throw Failure.server(status, message ?? HTTPURLResponse.localizedString(forStatusCode: status))
        }
        return try parse(data, expectedCode: code)
    }

    static func parse(_ data: Data, expectedCode: String) throws -> Result {
        struct Response: Decodable {
            struct Item: Decodable {
                struct Output: Decodable { let type: String; let logs: String? }
                let type: String
                let status: String?
                let code: String?
                let outputs: [Output]?
            }
            let output: [Item]
        }
        let calls = try JSONDecoder().decode(Response.self, from: data).output.filter { $0.type == "code_interpreter_call" }
        guard calls.count == 1, let call = calls.first, let code = call.code else { throw Failure.incomplete }
        guard code.trimmingCharacters(in: .newlines) == expectedCode.trimmingCharacters(in: .newlines) else { throw Failure.differentCode }
        guard ["completed", "failed"].contains(call.status), let outputs = call.outputs else { throw Failure.incomplete }
        let logs = outputs.filter { $0.type == "logs" }.compactMap(\.logs).joined(separator: "\n")
        return Result(output: logs, hasError: call.status == "failed" || logs.contains("Traceback (most recent call last)"))
    }
}
