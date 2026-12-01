import Foundation
import CoreFoundation

/// Cumulative provider counters for one request. Unknown fields remain nil.
public struct ModelTokenUsage: Codable, Equatable, Sendable {
    public private(set) var input: Int?
    public private(set) var output: Int?
    public private(set) var total: Int?
    public private(set) var reasoning: Int?
    public private(set) var cacheRead: Int?
    public private(set) var cacheWrite: Int?

    public init() {}

    mutating func update(from event: [String: Any], format: ModelWireFormat) {
        let usage: [String: Any]?
        switch format {
        case .chat: usage = event["usage"] as? [String: Any]
        case .responses: usage = (event["response"] as? [String: Any])?["usage"] as? [String: Any]
        case .anthropic: usage = event["usage"] as? [String: Any] ?? (event["message"] as? [String: Any])?["usage"] as? [String: Any]
        case .gemini: usage = event["usageMetadata"] as? [String: Any]
        }
        guard let usage else { return }
        func count(_ key: String, in source: [String: Any]? = nil) -> Int? {
            guard let raw = (source ?? usage)[key] as? NSNumber, CFGetTypeID(raw) != CFBooleanGetTypeID(),
                  let value = raw as? Int, value >= 0 else { return nil }
            return value
        }
        switch format {
        case .chat, .responses:
            let chat = format == .chat
            input = count(chat ? "prompt_tokens" : "input_tokens") ?? input
            output = count(chat ? "completion_tokens" : "output_tokens") ?? output
            total = count("total_tokens") ?? total
            if let details = usage[chat ? "completion_tokens_details" : "output_tokens_details"] as? [String: Any] {
                reasoning = count("reasoning_tokens", in: details) ?? reasoning
            }
            if let details = usage[chat ? "prompt_tokens_details" : "input_tokens_details"] as? [String: Any] {
                cacheRead = count("cached_tokens", in: details) ?? cacheRead
                cacheWrite = count("cache_write_tokens", in: details) ?? cacheWrite
            }
        case .anthropic:
            let fresh = count("input_tokens") ?? input.map { $0 - (cacheRead ?? 0) - (cacheWrite ?? 0) }
            cacheRead = count("cache_read_input_tokens") ?? cacheRead
            cacheWrite = count("cache_creation_input_tokens") ?? cacheWrite
            if let fresh { input = Self.sum([fresh, cacheRead ?? 0, cacheWrite ?? 0]) }
            output = count("output_tokens") ?? output
            if let input, let output { total = Self.sum([input, output]) }
        case .gemini:
            let candidates = count("candidatesTokenCount") ?? output.map { $0 - (reasoning ?? 0) }
            input = count("promptTokenCount") ?? input
            reasoning = count("thoughtsTokenCount") ?? reasoning
            if let candidates { output = Self.sum([candidates, reasoning ?? 0]) }
            total = count("totalTokenCount") ?? total
            cacheRead = count("cachedContentTokenCount") ?? cacheRead
        }
    }

    public static func reportedTotal(in data: Data?) -> Int? {
        guard let data, let rounds = try? JSONDecoder().decode([UUID: Self].self, from: data) else { return nil }
        let totals = rounds.values.compactMap(\.total)
        return totals.isEmpty ? nil : sum(totals)
    }

    private static func sum(_ counts: [Int]) -> Int? {
        var value = 0
        for count in counts {
            let sum = value.addingReportingOverflow(count)
            guard !sum.overflow else { return nil }
            value = sum.partialValue
        }
        return value
    }
}
