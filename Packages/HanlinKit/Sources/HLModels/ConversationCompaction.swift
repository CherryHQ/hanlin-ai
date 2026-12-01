import CryptoKit
import Foundation

/// Summarize complete, older text turns. Keep opaque provider replay and attachments intact.
public enum ConversationCompaction {
    public struct Node: Codable, Sendable {
        public let firstKeptID: UUID
        let scope: ModelReplayScope
        let sourceDigest: Data
        let summary: String
    }

    public struct Anchor {
        public let id: UUID
        let saved: Node?

        public init(id: UUID, saved: Data?) {
            self.id = id
            self.saved = saved.flatMap { try? PropertyListDecoder().decode(Node.self, from: $0) }
        }
    }

    public static func compact(_ messages: [[String: Any]], window: Int, outputTokens: Int, forced: Bool = false,
                               tools: [[String: Any]] = [], planningMessages: [[String: Any]] = [],
                               anchors: [Int: Anchor] = [:], scope: ModelReplayScope? = nil,
                               save: (Node) -> Void = { _ in }, summarize: (String) async throws -> String) async throws -> [[String: Any]] {
        guard window >= 1024 else { return messages }
        let reserve = max(min(16_384, window / 2), min(outputTokens, window - 1))
        let budget = window - reserve
        var start = 0
        while start < messages.count, ["system", "developer"].contains(messages[start]["role"] as? String) { start += 1 }
        guard start < messages.count, messages[start]["role"] as? String == "user" else { return messages }

        let costs = messages.map(messageCost)
        let fixedCost = tools.reduce(0) { $0 + jsonCost($1) } + planningMessages.reduce(0) { $0 + messageCost($1) }
        let historyBudget = max(0, budget - fixedCost - costs[..<start].reduce(0, +))
        let recentBudget = min(20_480, historyBudget / 2)
        var suffixCost = costs[start...].reduce(0, +)
        guard forced || suffixCost > historyBudget else { return messages }
        var end = start
        for i in start..<messages.count {
            let message = messages[i]
            let role = message["role"] as? String
            if role == "user", i > start, messages[i - 1]["role"] as? String == "assistant" {
                end = i
                if !forced && suffixCost <= recentBudget { break }
            }
            // Everything from the first tool/attachment turn onward stays in original wire format.
            guard role == "user" || role == "assistant", message["content"] is String,
                  message.keys.allSatisfy({ $0 == "role" || $0 == "content" }) else { break }
            suffixCost -= costs[i]
        }
        guard end > start else { return messages }

        var sourceStart = start
        var previousSummary: String?
        var endDigest: Data?
        if let scope, !anchors.isEmpty {
            var digest = SHA256()
            for i in start...end {
                if let anchor = anchors[i] {
                    let fingerprint = Data(digest.finalize())
                    if let saved = anchor.saved, saved.firstKeptID == anchor.id,
                       saved.scope == scope, saved.sourceDigest == fingerprint {
                        sourceStart = i
                        previousSummary = saved.summary
                    }
                    if i == end { endDigest = fingerprint }
                }
                guard i < end else { break }
                // Length-prefix each field so embedded role markers and newlines cannot alias another turn.
                for field in ["role", "content"] {
                    guard let text = messages[i][field] as? String else { return messages }
                    let bytes = Data(text.utf8)
                    var count = UInt64(bytes.count).bigEndian
                    withUnsafeBytes(of: &count) { digest.update(bufferPointer: $0) }
                    digest.update(data: bytes)
                }
            }
        }
        let chunkBudget = max(256, budget - min(1024, budget / 4))
        var chunks = [String]()
        var chunk = ""
        var used = 0
        for i in sourceStart..<end {
            guard let role = messages[i]["role"] as? String, let text = messages[i]["content"] as? String else { return messages }
            if !chunk.isEmpty, used + costs[i] > chunkBudget {
                chunks.append(chunk)
                chunk = ""
                used = 0
            }
            if costs[i] > chunkBudget {
                // A single pasted document may itself be larger than the summarizer input window.
                let byteLimit = (chunkBudget - 8) * 3
                var fragment = ""
                var bytes = 0
                for scalar in text.unicodeScalars {
                    let width = scalar.utf8.count
                    if bytes + width > byteLimit {
                        chunks.append("\(role): \(fragment)\n")
                        fragment = ""
                        bytes = 0
                    }
                    fragment.unicodeScalars.append(scalar)
                    bytes += width
                }
                chunk = "\(role): \(fragment)\n"
                used = estimate(fragment) + 8
            } else {
                chunk += "\(role): \(text)\n"
                used += costs[i]
            }
        }
        if !chunk.isEmpty { chunks.append(chunk) }
        var summaries = previousSummary.map { [$0] } ?? []
        for chunk in chunks {
            try Task.checkCancellation()
            let summary: String
            do {
                summary = try await summarize(chunk).trimmingCharacters(in: .whitespacesAndNewlines)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                return messages
            }
            guard !summary.isEmpty else { return messages }
            summaries.append(summary)
        }
        let summary = summaries.joined(separator: "\n")
        let history = "Earlier conversation summary:\n" + summary
        guard estimate(history) + 8 < costs[start..<end].reduce(0, +) else { return messages }
        if sourceStart != end, let scope, let digest = endDigest, let anchor = anchors[end] {
            save(Node(firstKeptID: anchor.id, scope: scope, sourceDigest: digest, summary: summary))
        }
        return Array(messages[..<start]) + [["role": "user", "content": history]] + Array(messages[end...])
    }

    public struct RejectedRequest: LocalizedError {
        public let status: Int
        public let body: String

        public init(status: Int, body: String) {
            self.status = status
            self.body = body
        }

        public var errorDescription: String? { "HTTP \(status) · \(body)" }

        var isContextOverflow: Bool {
            guard [400, 413, 422].contains(status) else { return false }
            // Inspect the provider's error fields only. Some responses echo the user's input.
            let json = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any]
            let error = json?["error"] as? [String: Any] ?? json
            let code = (error?["code"] as? String ?? "").lowercased()
            if ["context_length_exceeded", "context_window_exceeded", "prompt_too_long"].contains(code) { return true }
            let message = (error?["message"] as? String ?? (json == nil ? body : "")).lowercased()
            return ["maximum context length", "exceeds the context window", "prompt is too long",
                    "input token count exceeds", "input token count (", "context length exceeded",
                    "上下文长度超过", "超过最大上下文长度"].contains { marker in
                message.contains(marker) && (marker != "input token count (" || message.contains("exceeds"))
            }
        }
    }

    /// Retry only an HTTP rejection received before the model stream and its tool calls begin.
    public static func sendWithOverflowRecovery<Result>(
        send: () async throws -> Result, shorten: () async throws -> Bool
    ) async throws -> Result {
        try Task.checkCancellation()
        do {
            return try await send()
        } catch let error as RejectedRequest where error.isContextOverflow {
            try Task.checkCancellation()
            guard try await shorten() else { throw error }
            try Task.checkCancellation()
            return try await send()
        }
    }

    private static func messageCost(_ message: [String: Any]) -> Int {
        // Formatting overhead is approximate; provider tokenizers and image tiling differ.
        var total = 8
        for (key, value) in message where key != "role" {
            if ["content", "parts"].contains(key), let blocks = value as? [[String: Any]] {
                total += blocks.reduce(0) { $0 + blockCost($1) }
            } else {
                total += jsonCost(value)
            }
        }
        return total
    }

    private static func blockCost(_ block: [String: Any]) -> Int {
        // Image tokens depend on resolution and model. Avoid counting transport base64 as prose.
        let type = block["type"] as? String
        let inline = block["inlineData"] as? [String: Any] ?? block["inline_data"] as? [String: Any]
        let mime = inline?["mimeType"] as? String ?? inline?["mime_type"] as? String
        if ["image_url", "input_image", "image"].contains(type) || mime?.hasPrefix("image/") == true {
            return 1024
        }
        return jsonCost(block)
    }

    private static func jsonCost(_ value: Any) -> Int {
        if let string = value as? String { return estimate(string) }
        if let object = value as? [String: Any] {
            return object.reduce(2) { $0 + estimate($1.key) + jsonCost($1.value) + 2 }
        }
        if let list = value as? [Any] { return list.reduce(2) { $0 + jsonCost($1) + 1 } }
        if let number = value as? NSNumber { return estimate(number.stringValue) }
        return 1
    }

    private static func estimate(_ text: String) -> Int {
        // UTF-8 bytes account for CJK text more accurately than a fixed character ratio.
        (text.utf8.count + 2) / 3
    }
}
