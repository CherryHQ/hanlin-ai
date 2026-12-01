import Foundation

/// Wire-independent metadata. The account's selected protocol determines how it is sent.
public struct ModelSpec: Decodable, Sendable {
    /// Base rates from the metadata snapshot, in USD per million tokens.
    public struct Cost: Decodable, Sendable {
        public let input: Double?
        public let output: Double?
        public let cacheRead: Double?
        public let cacheWrite: Double?

        enum CodingKeys: String, CodingKey {
            case input, output, cacheRead = "cache_read", cacheWrite = "cache_write"
        }
    }

    public let name: String?
    public let contextWindow: Int?
    public let maxOutput: Int?
    public let cost: Cost?
    public let efforts: [String]?
    public let inputs: [String]
    public let outputs: [String]
    public let temperature: Bool?
    public let compat: Compat?
    public let dedicatedSpeech: Bool?
    public let tools: Bool
    public let reasoning: Bool
    public let reasoningOptions: Bool

    public func outputLimit(_ requested: Int) -> Int {
        guard requested > 0, let maxOutput, maxOutput > 0 else { return requested }
        return min(requested, maxOutput)
    }

    static func lowHighMaxEffort(_ level: Int, supported: [String]?) -> String? {
        guard (1...3).contains(level) else { return nil }
        return effort(["low", "high", "max"][level - 1], supported: supported)
    }

    /// Choose the nearest supported positive effort, preferring the lower tier on a tie.
    /// An unfamiliar set of wire values leaves the choice to the provider.
    public static func effort(_ requested: String, supported efforts: [String]?) -> String? {
        guard let efforts else { return requested }
        if efforts.contains(requested) { return requested }
        let ordered = ["minimal", "low", "medium", "high", "xhigh", "max"]
        guard let target = ordered.firstIndex(of: requested) else { return nil }
        let permitted = ordered.indices.filter { efforts.contains(ordered[$0]) }
        return permitted.min { abs($0 - target) < abs($1 - target) }.map { ordered[$0] }
    }
}
