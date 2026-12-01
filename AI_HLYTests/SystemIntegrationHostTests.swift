import HLFoundation
import XCTest
@testable import AI_Hanlin

@MainActor
final class SystemIntegrationHostTests: XCTestCase {
    func testLockScreenNotificationDecisionResolvesPendingToolApproval() async throws {
        let gate = ToolExecutionApproval()

        let approveTask = Task<Bool, Never> {
            await gate.ask(.python("print(42)"))
        }
        await Task.yield()
        let approveID = try XCTUnwrap(gate.request?.id)
        ApprovalNotificationCenter.shared.registerResolver(for: approveID) { approved in
            gate.resolve(approved, for: approveID)
        }
        let handledApprove = ApprovalNotificationCenter.shared.handleDecision(
            ApprovalNotificationPayload.Decision(requestID: approveID, approved: true)
        )
        XCTAssertTrue(handledApprove)
        let approveOutcome = await approveTask.value
        XCTAssertTrue(approveOutcome)

        let rejectTask = Task<Bool, Never> {
            await gate.ask(.python("print(99)"))
        }
        await Task.yield()
        let rejectID = try XCTUnwrap(gate.request?.id)
        ApprovalNotificationCenter.shared.registerResolver(for: rejectID) { approved in
            gate.resolve(approved, for: rejectID)
        }
        let handledReject = ApprovalNotificationCenter.shared.handleDecision(
            ApprovalNotificationPayload.Decision(requestID: rejectID, approved: false)
        )
        XCTAssertTrue(handledReject)
        let rejectOutcome = await rejectTask.value
        XCTAssertFalse(rejectOutcome)
    }
}
