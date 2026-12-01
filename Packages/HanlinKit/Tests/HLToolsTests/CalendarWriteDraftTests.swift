import Foundation
import Testing
import HLTools

@Test @MainActor func eachWriteNeedsItsOwnDecisionAndWritesTheReviewedDraft() async throws {
    let args = #"{"type":"calendar","title":"复盘","start_date":"2026-11-24T14:00:00.500+08:00","end_date":"2026-11-24T14:30:00+08:00","location":"A","notes":"Review"}"#
    let draft = try CalendarWriteDraft(arguments: args)
    var decisions = 0
    var writes: [CalendarWriteDraft] = []
    for allow in [true, false, true] {
        do {
            try await draft.perform { proposed in
                #expect(proposed == draft)
                decisions += 1
                return allow
            } write: { writes.append($0) }
            #expect(allow)
        } catch CalendarWriteDraft.Failure.declined { #expect(!allow) }
    }
    #expect(decisions == 3 && writes == [draft, draft])
    #expect(draft.end!.timeIntervalSince(draft.start!) == 1799.5)
}

@Test @MainActor func cancelledApprovalNeverReachesWriter() async throws {
    let draft = try CalendarWriteDraft(arguments: #"{"type":"reminder","title":"Check","priority":"7","reminder_minutes":10}"#)
    #expect(draft.due == nil && draft.minutes == 10 && draft.priority == 7)
    var wrote = false
    let task = Task {
        try await draft.perform { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return true
        } write: { _ in wrote = true }
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(!wrote)
}

@Test func malformedDraftsNeverReachApproval() {
    for raw in [
        #"{"type":"calendar","title":"Meeting"}"#,
        #"{"type":"calendar","title":"Meeting","start_date":"2026-11-24T15:00:00Z","end_date":"2026-11-24T14:00:00Z"}"#,
        #"{"type":"reminder","title":"Test","due_date":"bad"}"#,
        #"{"type":"reminder","title":"Test","priority":true}"#,
        #"{"type":"reminder","title":"Test","priority":10}"#,
        #"{"type":"reminder","title":"   "}"#
    ] { #expect(throws: (any Error).self) { try CalendarWriteDraft(arguments: raw) } }
}
