import Foundation

/// Identifiers and payload parser for interactive Lock Screen tool approval notifications.
public enum ApprovalNotificationPayload {
    public static let categoryIdentifier = "HANLIN_TOOL_APPROVAL"
    public static let approveActionIdentifier = "HANLIN_TOOL_APPROVE"
    public static let rejectActionIdentifier = "HANLIN_TOOL_REJECT"
    public static let requestIDKey = "hanlin_approval_request_id"

    public struct Decision: Equatable, Sendable {
        public let requestID: UUID
        public let approved: Bool

        public init(requestID: UUID, approved: Bool) {
            self.requestID = requestID
            self.approved = approved
        }
    }

    public static func userInfo(for requestID: UUID) -> [String: String] {
        [requestIDKey: requestID.uuidString]
    }

    public static func parse(actionIdentifier: String, userInfo: [AnyHashable: Any]) -> Decision? {
        guard let rawID = userInfo[requestIDKey] as? String,
              let requestID = UUID(uuidString: rawID) else {
            return nil
        }
        switch actionIdentifier {
        case approveActionIdentifier:
            return Decision(requestID: requestID, approved: true)
        case rejectActionIdentifier:
            return Decision(requestID: requestID, approved: false)
        default:
            return nil
        }
    }
}
