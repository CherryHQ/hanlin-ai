import HLAgent
import Testing

@Test func steeringIsConsumedOnceWhileFollowUpsWaitForCompletion() {
    var queue = RunInputQueue()
    let acceptedBlank = queue.append("  ", afterResponse: false)
    #expect(!acceptedBlank)
    queue.append("after", afterResponse: true)
    queue.append("first", afterResponse: false)
    queue.append("second", afterResponse: false)
    let batch = queue.claimSteering()
    #expect(batch.map(\.text) == ["first", "second"])
    #expect(queue.claimSteering().isEmpty)
    queue.acknowledge(batch)
    #expect(queue.popNext()?.text == "after")
    #expect(queue.count == 0)
}

@Test func interruptionRecoversClaimedButUndeliveredInputAndDraft() {
    var queue = RunInputQueue()
    queue.append("direction", afterResponse: false)
    queue.append("later", afterResponse: true)
    _ = queue.claimSteering()
    #expect(queue.restore(draft: "draft") == "direction\n\nlater\n\ndraft")
    #expect(queue.count == 0)
}
