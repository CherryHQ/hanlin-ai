import Testing
import HLModels

@Test func onlyKnownHistoryLabelsAreRemovedRegardlessOfChunkBoundaries() {
    for (input, expected) in [
        ("<历史记录中示例的发言/>正文", "正文"),
        ("<Message from Example in the historical record/><div/>", "<div/>"),
        ("x < y", "x < y"), ("<div/> tail", "<div/> tail"), ("    <html>", "    <html>"),
        ("<Message from ", "<Message from "), ("<历史记录中其他的发言/>", "<历史记录中其他的发言/>")
    ] {
        for fragments in [[input], input.map(String.init)] {
            var filter = HistoryPrefixFilter(speakers: ["Example", "示例"])
            let result = fragments.map { filter.append($0) }.joined() + filter.finish()
            #expect(result == expected)
        }
    }
}

@Test func localChatSeparatesThinkingAndStopsAtWholeChatMLMarker() {
    let input = "plan</think><p>im_end im_start</p><|im_end|>ignored"
    for fragments in [[input], input.map(String.init)] {
        var stream = LocalChatStream(thinking: true)
        let parts = fragments.map { stream.append($0) } + [stream.finish()]
        #expect(parts.map(\.reasoning).joined() == "plan")
        #expect(parts.map(\.content).joined() == "<p>im_end im_start</p>")
        #expect(stream.stopped)
    }
    var stream = LocalChatStream(thinking: false)
    #expect(stream.append("literal<|im").content == "literal")
    #expect(stream.finish().content == "<|im")
}
