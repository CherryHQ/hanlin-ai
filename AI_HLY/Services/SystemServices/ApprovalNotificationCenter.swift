import Foundation
import HLFoundation
import UIKit
import UserNotifications

/// Posts interactive Lock Screen approval notifications when the app is backgrounded
/// and routes user Approve/Reject responses directly back to the active approval handler.
@MainActor
final class ApprovalNotificationCenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ApprovalNotificationCenter()

    private var resolvers: [UUID: (Bool) -> Void] = [:]
    private var configured = false

    private override init() {
        super.init()
    }

    func configure() {
        guard !configured else { return }
        configured = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let approve = UNNotificationAction(
            identifier: ApprovalNotificationPayload.approveActionIdentifier,
            title: String(localized: "允许"),
            options: [.authenticationRequired]
        )
        let reject = UNNotificationAction(
            identifier: ApprovalNotificationPayload.rejectActionIdentifier,
            title: String(localized: "拒绝"),
            options: [.destructive]
        )
        let category = UNNotificationCategory(
            identifier: ApprovalNotificationPayload.categoryIdentifier,
            actions: [approve, reject],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
    }

    func registerResolver(for requestID: UUID, resolve: @escaping (Bool) -> Void) {
        resolvers[requestID] = resolve
    }

    func unregisterResolver(for requestID: UUID) {
        resolvers.removeValue(forKey: requestID)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [requestID.uuidString])
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [requestID.uuidString])
    }

    /// Posts an approval notification if the app is currently backgrounded or inactive.
    func postIfBackgrounded(requestID: UUID, title: String, summary: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        post(requestID: requestID, title: title, summary: summary)
    }

    func post(requestID: UUID, title: String, summary: String) {
        configure()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = String(summary.prefix(200))
        content.sound = .default
        content.categoryIdentifier = ApprovalNotificationPayload.categoryIdentifier
        content.userInfo = ApprovalNotificationPayload.userInfo(for: requestID)

        let request = UNNotificationRequest(identifier: requestID.uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    @discardableResult
    func handleDecision(_ decision: ApprovalNotificationPayload.Decision) -> Bool {
        guard let resolve = resolvers.removeValue(forKey: decision.requestID) else { return false }
        resolve(decision.approved)
        return true
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let actionID = response.actionIdentifier
        let userInfo = response.notification.request.content.userInfo
        if let decision = ApprovalNotificationPayload.parse(actionIdentifier: actionID, userInfo: userInfo) {
            Task { @MainActor in
                _ = self.handleDecision(decision)
                completionHandler()
            }
        } else {
            completionHandler()
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
