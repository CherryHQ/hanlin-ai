import Foundation
import HLFoundation
#if canImport(ActivityKit) && os(iOS)
import ActivityKit

/// Manages Live Activity lifecycle for active chat / agent runs.
@MainActor
final class RunActivityManager {
    static let shared = RunActivityManager()
    private var activities: [UUID: Activity<RunActivityAttributes>] = [:]

    private init() {}

    func start(runID: UUID, title: String, status: String = String(localized: "正在思考")) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = RunActivityAttributes(runID: runID, title: title)
        let state = RunActivityAttributes.ContentState(status: status, progress: 0.1, awaitingApproval: false)
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(300))
        if let activity = try? Activity.request(attributes: attributes, content: content, pushType: nil) {
            activities[runID] = activity
        }
    }

    func update(runID: UUID, status: String, progress: Double, awaitingApproval: Bool = false) {
        guard let activity = activities[runID] else { return }
        let state = RunActivityAttributes.ContentState(
            status: status,
            progress: min(max(progress, 0), 1),
            awaitingApproval: awaitingApproval
        )
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(300))
        Task { await activity.update(content) }
    }

    func end(runID: UUID, finalStatus: String = String(localized: "已完成")) {
        guard let activity = activities.removeValue(forKey: runID) else { return }
        let state = RunActivityAttributes.ContentState(status: finalStatus, progress: 1.0, awaitingApproval: false)
        let content = ActivityContent(state: state, staleDate: nil)
        Task { await activity.end(content, dismissalPolicy: .default) }
    }
}
#endif
