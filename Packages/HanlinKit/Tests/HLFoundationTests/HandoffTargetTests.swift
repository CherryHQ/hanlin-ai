import Foundation
import HLFoundation
import Testing

@Test func handoffRequiresKnownVersionTypeAndIdentifier() throws {
    let activity = NSUserActivity(activityType: HandoffTarget.activityType)
    for kind in [HandoffTarget.Kind.chat, .document, .output] {
        let target = HandoffTarget(kind, id: UUID())
        target.configure(activity, title: "Continue")
        #expect(HandoffTarget(activity: activity) == target)
        #expect(Set(activity.userInfo?.compactMap { $0.key as? String } ?? []) == ["version", "kind", "id"])
        #expect(activity.isEligibleForHandoff && !activity.isEligibleForSearch)
    }
    let original = activity.userInfo
    for (key, invalid) in [("kind", "unknown"), ("version", "2"), ("id", "bad")] {
        activity.userInfo = original
        activity.addUserInfoEntries(from: [key: invalid])
        #expect(HandoffTarget(activity: activity) == nil)
    }
    let unrelated = NSUserActivity(activityType: "unrelated")
    unrelated.userInfo = original
    #expect(HandoffTarget(activity: unrelated) == nil)
}
