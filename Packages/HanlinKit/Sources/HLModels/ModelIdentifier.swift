import Foundation

public enum ModelIdentifier {
    /// Agent names wrap a stored base model name. Its provider suffix belongs to that base model.
    public static func baseRecordName(_ stored: String) -> String {
        guard let marker = stored.range(of: "_agent_", options: .backwards),
              UUID(uuidString: String(stored[marker.upperBound...])) != nil else { return stored }
        return String(stored[..<marker.lowerBound])
    }

    /// Decode exactly one layer of each local suffix, preserving all characters in the provider ID.
    /// Call only for names from storage. Directory and manually supplied wire IDs are already final.
    public static func wireName(_ stored: String) -> String {
        let base = baseRecordName(stored)
        if let marker = base.range(of: "_repeat_", options: .backwards), marker.upperBound < base.endIndex {
            return String(base[..<marker.lowerBound])
        }
        if base.hasSuffix("_hanlin") { return String(base.dropLast("_hanlin".count)) }
        return base
    }
}
