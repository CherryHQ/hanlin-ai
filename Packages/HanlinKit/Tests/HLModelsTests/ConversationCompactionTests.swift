import Foundation
import Testing
import HLModels

@Test func compactionPreservesInstructionsLatestQuestionAndToolReplay() async throws {
    let text = String(repeating: "earlier ", count: 140)
    let history: [[String: Any]] = [
        ["role": "system", "content": "system"],
        ["role": "user", "content": text], ["role": "assistant", "content": text],
        ["role": "user", "content": "look up inventory"],
        ["role": "assistant", "tool_calls": [["id": "abc"]], "content": ""],
        ["role": "tool", "tool_call_id": "abc", "content": "nine"],
        ["role": "assistant", "content": "nine units"], ["role": "user", "content": "order one"]
    ]
    var sources: [String] = []
    let result = try await ConversationCompaction.compact(history, window: 1024, outputTokens: 0) {
        sources.append($0)
        return "Earlier facts"
    }
    #expect(sources.count == 2)
    #expect(result.first?["content"] as? String == "system")
    #expect(result[1]["role"] as? String == "user")
    #expect(result[1]["content"] as? String == "Earlier conversation summary:\nEarlier facts\nEarlier facts")
    #expect(NSArray(array: Array(result.dropFirst(2))) == NSArray(array: Array(history.dropFirst(3))))
}

@Test func compactionLeavesSmallConversationsAndOpaqueOldTurnsUntouched() async throws {
    let history: [[String: Any]] = [["role": "user", "content": "start"],
        ["role": "assistant", "content": "", "reasoning_details": [["signature": "opaque"]]],
        ["role": "user", "content": String(repeating: "long message", count: 160)]]
    for window in [1024, 4096] {
        let actual = try await ConversationCompaction.compact(history, window: window, outputTokens: 0) { _ in
            Issue.record("Unexpected summarization")
            return ""
        }
        #expect(NSArray(array: actual) == NSArray(array: history))
    }
}

@Test func compactionChunksOversizedHistoryAndKeepsCurrentUserWithSearchContext() async throws {
    let document = String(repeating: "会议📋", count: 1600)
    let messages: [[String: Any]] = [["role": "user", "content": document], ["role": "assistant", "content": "ok"],
        ["role": "user", "content": "latest question"], ["role": "user", "content": String(repeating: "search", count: 600)]]
    var pieces = [String]()
    let compacted = try await ConversationCompaction.compact(messages, window: 2048, outputTokens: 0) {
        pieces.append($0)
        return "meeting"
    }
    #expect(pieces.count > 1)
    #expect(pieces.allSatisfy { $0.utf8.count < 3072 && !$0.contains("latest question") })
    #expect(compacted.suffix(2).compactMap { $0["content"] as? String } == messages.suffix(2).compactMap { $0["content"] as? String })
    let fallback = try await ConversationCompaction.compact(messages, window: 2048, outputTokens: 0) { _ in throw URLError(.timedOut) }
    #expect(NSArray(array: fallback) == NSArray(array: messages))
}

@Test func contextRejectionRetriesExactlyOnceWithAShorterHistory() async throws {
    var sends = 0
    var history: [[String: Any]] = [["role": "user", "content": String(repeating: "historical detail ", count: 50)],
        ["role": "assistant", "content": "done"], ["role": "user", "content": "latest"]]
    let result = try await ConversationCompaction.sendWithOverflowRecovery {
        sends += 1
        if sends == 1 {
            throw ConversationCompaction.RejectedRequest(status: 400, body: #"{"error":{"code":"context_length_exceeded"}}"#)
        }
        return history.count
    } shorten: {
        history = try await ConversationCompaction.compact(history, window: 128000, outputTokens: 0, forced: true) { _ in "facts" }
        return history.count == 2
    }
    #expect(sends == 2 && result == 2)
    #expect(history.last?["content"] as? String == "latest")
}

@Test func repeatedOverflowAndUnrelatedFailuresPropagate() async {
    for (status, body, canShorten, expectedSends, expectedShorten) in [
        (400, "prompt is too long", true, 2, 1),
        (400, "prompt is too long", false, 1, 1),
        (429, "prompt is too long", true, 1, 0),
        (400, #"{"error":{"message":"invalid tool"},"input":"prompt is too long"}"#, true, 1, 0)
    ] {
        var sends = 0
        var reductions = 0
        do {
            let _: Void = try await ConversationCompaction.sendWithOverflowRecovery {
                sends += 1
                throw ConversationCompaction.RejectedRequest(status: status, body: body)
            } shorten: {
                reductions += 1
                return canShorten
            }
            Issue.record("Expected rejection")
        } catch let error as ConversationCompaction.RejectedRequest {
            #expect(error.status == status && error.body == body)
        } catch { Issue.record("Unexpected error") }
        #expect(sends == expectedSends && reductions == expectedShorten)
    }
}

@Test func contextBudgetIncludesSchemasPlanningImagesAndNestedToolResults() async throws {
    let previous: [[String: Any]] = [
        ["role": "user", "content": String(repeating: "previous ", count: 30)], ["role": "assistant", "content": "done"]
    ]
    let question = ["role": "user", "content": "latest"]
    let large = String(repeating: "文字", count: 350)
    let inputs: [([[String: Any]], [[String: Any]], [[String: Any]])] = [
        ([question], [["type": "function", "function": ["description": large]]], []),
        ([question], [], [["role": "user", "content": large]]),
        ([["role": "user", "content": [["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,AAA"]]]]], [], []),
        ([question, ["type": "function_call_output", "output": large]], [], []),
        ([question, ["role": "user", "parts": [["functionResponse": ["response": ["output": large]]]]]], [], [])
    ]
    for (tail, tools, planning) in inputs {
        let result = try await ConversationCompaction.compact(previous + tail, window: 1024, outputTokens: 0,
            tools: tools, planningMessages: planning) { transcript in
                #expect(!transcript.contains(large) && !transcript.contains("latest"))
                return "done"
            }
        #expect(result.count == tail.count + 1)
        #expect(NSArray(array: Array(result.dropFirst())) == NSArray(array: tail))
    }
}

@Test func transportEncodingDoesNotInflateImageTokenEstimate() async throws {
    let jpegURL = "data:image/jpeg;base64," + String(repeating: "A", count: 120_000)
    let history: [[String: Any]] = [["role": "user", "content": "old question"],
        ["role": "assistant", "content": "old reply"],
        ["role": "user", "content": [["type": "image_url", "image_url": ["url": jpegURL]]]]]
    let result = try await ConversationCompaction.compact(history, window: 8192, outputTokens: 0) { _ in
        Issue.record("Image transport encoding triggered text summarization")
        return ""
    }
    #expect(NSArray(array: result) == NSArray(array: history))
}

@Test func persistedSummaryMatchesBranchPrefixAndProviderAcrossReloads() async throws {
    let id = UUID()
    let scope = ModelReplayScope(provider: "p", model: "m", format: "chat", endpoint: "https://example.org", credential: "a")
    let otherScope = ModelReplayScope(provider: "p", model: "m", format: "chat", endpoint: "https://example.org", credential: "b")
    let history = [["role": "user", "content": String(repeating: "old facts ", count: 100)],
                   ["role": "assistant", "content": "answer"], ["role": "user", "content": "latest"]]
    var node: ConversationCompaction.Node?
    _ = try await ConversationCompaction.compact(history, window: 1024, outputTokens: 0, forced: true,
        anchors: [2: .init(id: id, saved: nil)], scope: scope, save: { node = $0 }) { _ in "saved facts" }
    let stored = try PropertyListEncoder().encode(try #require(node))
    for (anchorID, routing, edit, calls) in [(id, scope, false, 0), (UUID(), scope, false, 1),
                                              (id, otherScope, false, 1), (id, scope, true, 1)] {
        var copy = history
        if edit { copy[0]["content"] = "changed " + (copy[0]["content"] ?? "") }
        var generated = 0
        let result = try await ConversationCompaction.compact(copy, window: 1024, outputTokens: 0, forced: true,
            anchors: [2: .init(id: anchorID, saved: stored)], scope: routing) { _ in
                generated += 1
                return "new facts"
            }
        #expect(generated == calls)
        #expect(result.first?["content"] as? String == "Earlier conversation summary:\n" + (calls == 0 ? "saved facts" : "new facts"))
    }
    let expanded = history + [["role": "assistant", "content": "fresh reply"], ["role": "user", "content": "next"]]
    var transcript = ""
    _ = try await ConversationCompaction.compact(expanded, window: 4096, outputTokens: 0, forced: true,
        anchors: [2: .init(id: id, saved: stored), 4: .init(id: UUID(), saved: nil)], scope: scope) {
            transcript += $0
            return "increment"
        }
    #expect(!transcript.contains("old facts") && transcript.contains("fresh reply"))
}
