import Foundation
#if canImport(ActivityKit) && os(iOS)
import ActivityKit

/// Shared ActivityKit attributes for Dynamic Island & Lock Screen agent run progress.
public struct RunActivityAttributes: ActivityAttributes, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        public var status: String
        public var progress: Double
        public var awaitingApproval: Bool

        public init(status: String, progress: Double, awaitingApproval: Bool) {
            self.status = status
            self.progress = progress
            self.awaitingApproval = awaitingApproval
        }
    }

    public var runID: UUID
    public var title: String

    public init(runID: UUID, title: String) {
        self.runID = runID
        self.title = title
    }
}
#endif
