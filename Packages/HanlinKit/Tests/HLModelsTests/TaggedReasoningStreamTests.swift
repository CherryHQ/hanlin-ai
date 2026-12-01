import Testing
import HLModels

@Test func glmTaggedReasoningMatchesAcrossAllTwoPartSplits() {
    for (input, reasoning, body) in [
        ("\n<think>two words\n下一步</think>  <p>answer</p>", "two words\n下一步", "  <p>answer</p>"),
        ("  3 < 4", "", "  3 < 4"), ("<thi", "", "<thi"),
        ("<think>unfinished</th", "unfinished</th", ""),
        ("literal <think> block", "", "literal <think> block")
    ] {
        for split in 0...input.count {
            var stream = TaggedReasoningStream(enabled: true)
            let first = stream.consume(String(input.prefix(split)), finished: false)
            let last = stream.consume(String(input.dropFirst(split)), finished: true)
            #expect(first.reasoning + last.reasoning == reasoning)
            #expect(first.content + last.content == body)
        }
    }
}
