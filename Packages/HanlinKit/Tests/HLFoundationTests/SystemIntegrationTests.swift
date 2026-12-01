import Foundation
import Testing
@testable import HLFoundation

@Test func pendingShareTaskStoreRoundTripsFIFOAndDeepLinks() throws {
    let dir = URL.temporaryDirectory.appending(path: "hanlin-share-test-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = PendingShareTaskStore(directory: dir)
    let first = PendingShareTask(
        createdAt: Date(timeIntervalSince1970: 100),
        prompt: "总结这段文字",
        sharedText: "Hello from Share Extension",
        sharedURL: URL(string: "https://example.com/article"),
        origin: .shareExtension
    )
    let second = PendingShareTask(
        createdAt: Date(timeIntervalSince1970: 200),
        prompt: "今日晨报",
        origin: .widget
    )

    try store.enqueue(second)
    try store.enqueue(first)
    #expect(store.list().map(\.id) == [first.id, second.id])
    #expect(first.composedDraft == "总结这段文字\n\nHello from Share Extension\n\nhttps://example.com/article")

    let link = PendingShareTaskStore.deepLinkURL(for: first.id)
    #expect(PendingShareTaskStore.parseShareTaskID(from: link) == first.id)
    #expect(PendingShareTaskStore.parseShareTaskID(from: URL(string: "https://example.com?id=\(first.id.uuidString)")!) == nil)

    let consumed = try store.consume(first.id)
    #expect(consumed == first)
    #expect(store.list().map(\.id) == [second.id])

    let remaining = try store.consumeAll()
    #expect(remaining == [second])
    #expect(store.list().isEmpty)
}

@Test func approvalNotificationPayloadParsesApproveRejectAndIgnoresInvalid() {
    let id = UUID()
    let info = ApprovalNotificationPayload.userInfo(for: id)

    let approved = ApprovalNotificationPayload.parse(
        actionIdentifier: ApprovalNotificationPayload.approveActionIdentifier,
        userInfo: info
    )
    #expect(approved == ApprovalNotificationPayload.Decision(requestID: id, approved: true))

    let rejected = ApprovalNotificationPayload.parse(
        actionIdentifier: ApprovalNotificationPayload.rejectActionIdentifier,
        userInfo: info
    )
    #expect(rejected == ApprovalNotificationPayload.Decision(requestID: id, approved: false))

    #expect(ApprovalNotificationPayload.parse(actionIdentifier: "OTHER", userInfo: info) == nil)
    #expect(ApprovalNotificationPayload.parse(actionIdentifier: ApprovalNotificationPayload.approveActionIdentifier, userInfo: [:]) == nil)
}
