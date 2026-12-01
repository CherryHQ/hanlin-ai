import Foundation

public struct HandoffTarget: Hashable, Sendable {
    public enum Kind: String, Sendable { case chat, document, output }
    public static let activityType = "cherryai.com.AI-Hanlin.continue-item"
    public let kind: Kind
    public let id: UUID

    public init(_ kind: Kind, id: UUID) {
        self.kind = kind
        self.id = id
    }

    public init?(activity: NSUserActivity) {
        guard activity.activityType == Self.activityType,
              activity.userInfo?["version"] as? String == "1",
              let type = activity.userInfo?["kind"] as? String, let kind = Kind(rawValue: type),
              let value = activity.userInfo?["id"] as? String, let id = UUID(uuidString: value) else { return nil }
        self.init(kind, id: id)
    }

    public func configure(_ activity: NSUserActivity, title: String) {
        activity.title = title
        activity.userInfo = ["version": "1", "kind": kind.rawValue, "id": id.uuidString]
        activity.requiredUserInfoKeys = ["version", "kind", "id"]
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = false
        activity.isEligibleForPublicIndexing = false
        #if os(iOS)
        activity.isEligibleForPrediction = false
        #endif
    }
}
