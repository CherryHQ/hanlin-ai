import Foundation
import Testing
import HLModels

@Test func probesUseChosenProtocolAndOriginalModelID() throws {
    let url = try #require(URL(string: "https://fixture.example/v1/chat/completions"))
    for (format, path, header) in [(ModelWireFormat.chat, "/v1/chat/completions", "Authorization"),
        (.responses, "/v1/responses", "Authorization"), (.anthropic, "/v1/messages", "x-api-key"),
        (.gemini, "/v1/models/model_repeat_v2:streamGenerateContent", "x-goog-api-key")] {
        let probe = ChatCapabilityProbe(format: format, company: "CUSTOM", endpoint: url, model: "model_repeat_v2", key: "fixture")
        let request = try probe.request(for: .text, messages: [["role": "user", "content": "OK"]])
        #expect(request.url?.path == path)
        #expect(request.value(forHTTPHeaderField: header) != nil)
        #expect(request.url?.host == "fixture.example")
        if format != .gemini {
            let data = try #require(request.httpBody)
            let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(json["model"] as? String == "model_repeat_v2")
        }
    }
}

@Test func visionAndReasoningRequireOutputEvidence() throws {
    var state = ChatProbeEvidence(format: .chat)
    try state.consume(["choices": [["delta": ["content": "AI-"]]]])
    #expect(!state.confirms(.text))
    try state.consume(["choices": [["delta": ["content": "HLY"], "finish_reason": "stop"]]])
    #expect(state.confirms(.vision))
    #expect(state.confirms(.reasoningOff))
    try state.consume(["choices": [], "usage": ["completion_tokens_details": ["reasoning_tokens": 17]]])
    #expect(state.confirms(.reasoningOn))
    #expect(!state.confirms(.reasoningOff))
}

@Test func toolProbeRequiresFinishedMatchingCall() throws {
    var state = ChatProbeEvidence(format: .responses)
    try state.consume(["type": "response.function_call_arguments.delta", "delta": "{}"])
    #expect(!state.confirms(.tool))
    try state.consume(["type": "response.completed", "response": ["output": [
        ["type": "function_call", "call_id": "t", "name": "get_current_time", "arguments": "{}"]]]])
    #expect(state.confirms(.tool))
    var wrong = ChatProbeEvidence(format: .responses)
    try wrong.consume(["type": "response.completed", "response": ["output": [
        ["type": "function_call", "call_id": "t", "name": "other", "arguments": "{}"]]]])
    #expect(!wrong.confirms(.tool))
}

@Test func malformedErrorAndEmptyChatCannotConfirmText() throws {
    var state = ChatProbeEvidence(format: .chat)
    try state.consume(["choices": [["delta": [:], "finish_reason": "stop"]]])
    #expect(!state.confirms(.text))
    #expect(throws: (any Error).self) { try state.consume(["error": ["message": "denied"]]) }
}

@Test func anthropicRedactedThinkingIsStillEvidenceOfReasoning() throws {
    var state = ChatProbeEvidence(format: .anthropic)
    try state.consume(["type": "content_block_start", "index": 0, "content_block": ["type": "redacted_thinking", "data": "opaque"]])
    try state.consume(["type": "content_block_stop", "index": 0])
    try state.consume(["type": "message_delta", "delta": ["stop_reason": "end_turn"]])
    #expect(!state.confirms(.reasoningOn))
    try state.consume(["type": "message_stop"])
    #expect(state.confirms(.reasoningOn))
    #expect(!state.confirms(.reasoningOff))
}

@Test func geminiVisionProbeRequiresActualOCRText() throws {
    var wrong = ChatProbeEvidence(format: .gemini)
    try wrong.consume(["candidates": [["content": ["parts": [["text": "Image received"]]], "finishReason": "STOP"]]])
    #expect(wrong.confirms(.text))
    #expect(!wrong.confirms(.vision))
    var right = ChatProbeEvidence(format: .gemini)
    try right.consume(["candidates": [["content": ["parts": [["text": "AI-HLY"]]], "finishReason": "STOP"]]])
    #expect(right.confirms(.vision))
}

@Test func byteStreamProbeRejectsHeartbeatAndTruncatedReply() async throws {
    func bytes(_ text: String) -> AsyncStream<UInt8> {
        AsyncStream { continuation in
            for byte in text.utf8 { continuation.yield(byte) }
            continuation.finish()
        }
    }
    let probe = ChatCapabilityProbe(format: .chat, company: "fixture", endpoint: try #require(URL(string: "https://example.org/v1")), model: "fixture", key: "")
    let delta = "data: {\"choices\":[{\"delta\":{\"content\":\"OK\"}}]}\n\n"
    #expect(try await !probe.confirmsResponse(.text, bytes: bytes(": keepalive\r\n\r\n")))
    #expect(try await !probe.confirmsResponse(.text, bytes: bytes(delta)))
    let done = "data:{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata:[DONE]\n\n"
    #expect(try await probe.confirmsResponse(.text, bytes: bytes(delta+done)))
}

@Test func unterminatedToolFinishCannotConfirmOrDispatchACall() async throws {
    let endpoint = try #require(URL(string: "https://fixture.example/v1/chat/completions"))
    let probe = ChatCapabilityProbe(format: .chat, company: "CUSTOM", endpoint: endpoint, model: "test", key: "")
    let delta = #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"t","function":{"name":"get_current_time","arguments":"{}"}}]}}]}"#
    let terminal = #"{"choices":[{"delta":{},"finish_reason":"tool_calls"}]}"#
    func bytes(_ suffix: String) -> AsyncStream<UInt8> {
        AsyncStream { stream in
            for byte in ("data:" + delta + "\n\ndata:" + terminal + suffix).utf8 { stream.yield(byte) }
            stream.finish()
        }
    }
    #expect(try await !probe.confirmsResponse(.tool, bytes: bytes("\n")))
    #expect(try await probe.confirmsResponse(.tool, bytes: bytes("\n\n")))
}

@Test func namedNativeEventsAndPostFinishErrorsAreHonored() async throws {
    func bytes(_ input: String) -> AsyncStream<UInt8> {
        AsyncStream { stream in
            for byte in input.utf8 { stream.yield(byte) }
            stream.finish()
        }
    }
    let endpoint = try #require(URL(string: "https://fixture.example/v1/responses"))
    let probe = ChatCapabilityProbe(format: .responses, company: "CUSTOM", endpoint: endpoint, model: "test", key: "")
    let good = "event: ping\ndata: alive\n\nevent: response.output_text.delta\ndata: {\"delta\":\"OK\"}\n\nevent: response.completed\ndata: {\"response\":{\"output\":[]}}\n\n"
    #expect(try await probe.confirmsResponse(.text, bytes: bytes(good)))
    for detail in ["quota exceeded", "{\"message\":\"quota exceeded\"}", "[DONE]"] {
        await #expect(throws: (any Error).self) {
            try await probe.confirmsResponse(.text, bytes: bytes(good + "event: error\ndata: " + detail + "\n\n"))
        }
    }
}
