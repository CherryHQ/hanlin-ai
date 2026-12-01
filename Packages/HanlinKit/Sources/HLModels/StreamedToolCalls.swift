import Foundation

/// Buffers interleaved tool arguments and validates the entire batch before execution.
public struct StreamedToolCalls {
    public struct Call {
        public let id: String
        public let name: String
        public let arguments: String
        public fileprivate(set) var rejection: String?

        public var chatMessageItem: [String: Any] {
            ["id": id, "type": "function", "function": ["name": name, "arguments": arguments]]
        }
    }

    private struct Fragment {
        var id = ""
        var name = ""
        var arguments = ""
    }
    private var fragments: [Int: Fragment] = [:]
    public init() {}

    public mutating func append(_ raw: [String: Any]) throws -> String? {
        guard let index = raw["index"] as? Int, index >= 0 else { throw URLError(.cannotParseResponse) }
        var part = fragments[index] ?? Fragment()
        if let id = raw["id"] as? String, !id.isEmpty {
            guard part.id.isEmpty || part.id == id else { throw URLError(.cannotParseResponse) }
            part.id = id
        }
        let function = raw["function"] as? [String: Any]
        if let name = function?["name"] as? String, !name.isEmpty {
            // Compatible gateways can send incremental fragments or repeat the full name.
            if name.hasPrefix(part.name) { part.name = name } else { part.name += name }
        }
        let delta = function?["arguments"] as? String
        if let delta { part.arguments += delta }
        fragments[index] = part
        return delta?.isEmpty == false ? part.arguments : nil
    }

    public func completed(allowed: Set<String>) throws -> [Call] {
        let calls = try checkedBatch(allowed: allowed)
        guard calls.allSatisfy({ $0.rejection == nil }) else { throw URLError(.cannotParseResponse) }
        return calls
    }

    /// Correlatable errors can be returned to the model. Never execute a partially invalid batch.
    public func checkedBatch(allowed: Set<String>) throws -> [Call] {
        guard !fragments.isEmpty else { throw URLError(.cannotParseResponse) }
        var ids = Set<String>()
        var calls = try fragments.keys.sorted().map { index in
            let part = fragments[index]!
            guard !part.id.isEmpty, ids.insert(part.id).inserted, !part.name.isEmpty else {
                throw URLError(.cannotParseResponse)
            }
            let arguments = part.arguments.isEmpty ? "{}" : part.arguments
            var call = Call(id: part.id, name: part.name, arguments: arguments)
            if !allowed.contains(part.name) {
                call.rejection = "Tool is unavailable in this request: " + part.name
            } else if !((try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) is [String: Any]) {
                call.rejection = "Invalid arguments for " + part.name + ". Send a JSON object."
            }
            return call
        }
        if calls.contains(where: { $0.rejection != nil }) {
            for index in calls.indices where calls[index].rejection == nil {
                calls[index].rejection = "Not executed because another call in the batch was invalid. Resubmit the corrected batch."
            }
        }
        return calls
    }
}
