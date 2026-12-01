import Foundation
import Combine

@MainActor
public final class ToolApprovalGate<Proposal>: ObservableObject {
    public struct Request: Identifiable {
        public let id: UUID
        public let proposal: Proposal
    }

    @Published public private(set) var request: Request?
    private var pendingID: UUID?
    private var decision: CheckedContinuation<Bool, Never>?

    public init() {}

    public func ask(_ proposal: Proposal) async -> Bool {
        let id = UUID()
        return await withTaskCancellationHandler {
            guard !Task.isCancelled, decision == nil else { return false }
            return await withCheckedContinuation { continuation in
                decision = continuation
                pendingID = id
                request = Request(id: id, proposal: proposal)
            }
        } onCancel: {
            Task { @MainActor in
                self.resolve(false, for: id)
            }
        }
    }

    public func resolve(_ approved: Bool, for id: UUID? = nil) {
        if let id, id != pendingID { return }
        pendingID = nil
        let pending = decision
        decision = nil
        request = nil
        pending?.resume(returning: approved)
    }
}
