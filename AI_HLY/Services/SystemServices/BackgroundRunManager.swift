import BackgroundTasks
import Foundation
import UIKit

/// Manages background execution budgets for active agent runs.
/// Uses `BGContinuedProcessingTaskRequest` on iOS 26+ when permitted and falls back to `beginBackgroundTask` on iOS 18.
@MainActor
final class BackgroundRunManager {
    static let shared = BackgroundRunManager()
    static let taskIdentifierPrefix = "com.hanlin.run."

    private var activeBackgroundTasks: [UUID: UIBackgroundTaskIdentifier] = [:]
    private var expirationHandlers: [UUID: @MainActor () -> Void] = [:]

    private init() {}

    func begin(
        runID: UUID,
        title: String,
        subtitle: String = String(localized: "翰林正在处理"),
        onExpire: @escaping @MainActor () -> Void
    ) {
        end(runID: runID)
        expirationHandlers[runID] = onExpire

        let taskID = UIApplication.shared.beginBackgroundTask(withName: title) { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleExpiration(for: runID)
            }
        }
        if taskID != .invalid {
            activeBackgroundTasks[runID] = taskID
        }

        if #available(iOS 26.0, *) {
            submitContinuedProcessingTask(runID: runID, title: title, subtitle: subtitle)
        }
    }

    func end(runID: UUID) {
        expirationHandlers.removeValue(forKey: runID)
        if let taskID = activeBackgroundTasks.removeValue(forKey: runID), taskID != .invalid {
            UIApplication.shared.endBackgroundTask(taskID)
        }
    }

    private func handleExpiration(for runID: UUID) {
        let handler = expirationHandlers.removeValue(forKey: runID)
        if let taskID = activeBackgroundTasks.removeValue(forKey: runID), taskID != .invalid {
            UIApplication.shared.endBackgroundTask(taskID)
        }
        handler?()
    }

    @available(iOS 26.0, *)
    private func submitContinuedProcessingTask(runID: UUID, title: String, subtitle: String) {
        let identifier = Self.taskIdentifierPrefix + runID.uuidString
        let request = BGContinuedProcessingTaskRequest(
            identifier: identifier,
            title: title,
            subtitle: subtitle
        )
        request.strategy = .fail
        try? BGTaskScheduler.shared.submit(request)
    }
}
