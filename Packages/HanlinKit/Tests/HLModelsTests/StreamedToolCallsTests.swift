import Testing
import HLModels

@Test func interleavedToolsKeepIndependentIDsAndArguments() throws {
    var buffer = StreamedToolCalls()
    _ = try buffer.append(["index": 9, "id": "second", "function": ["name": "calendar", "arguments": "{"]])
    _ = try buffer.append(["index": 3, "id": "first", "function": ["name": "lookup", "arguments": "{}"]])
    _ = try buffer.append(["index": 9, "function": ["arguments": "\"limit\":2}"]])
    let calls = try buffer.completed(allowed: ["calendar", "lookup"])
    #expect(calls.map(\.id) == ["first", "second"])
    #expect(calls[1].arguments == "{\"limit\":2}")
    #expect(calls[0].chatMessageItem["id"] as? String == "first")
    #expect(throws: (any Error).self) { try buffer.completed(allowed: ["lookup"]) }
}

@Test func malformedSecondCallRejectsWholeBatch() throws {
    var buffer = StreamedToolCalls()
    _ = try buffer.append(["index": 0, "id": "1", "function": ["name": "lookup"]])
    _ = try buffer.append(["index": 1, "id": "2", "function": ["name": "lookup", "arguments": "{"]])
    #expect(throws: (any Error).self) { try buffer.completed(allowed: ["lookup"]) }
}

@Test func splitFunctionNamesSurviveInterleavedArgumentDeltas() throws {
    var buffer = StreamedToolCalls()
    _ = try buffer.append(["index": 0, "id": "one", "function": ["name": "get_", "arguments": "{"]])
    _ = try buffer.append(["index": 0, "function": ["name": "weather", "arguments": "}"]])
    _ = try buffer.append(["index": 0, "function": ["name": "get_weather"]])
    let calls = try buffer.completed(allowed: ["get_weather"])
    #expect(calls.first?.name == "get_weather")
    #expect(calls.first?.arguments == "{}")
}

@Test func correctableBatchReturnsOneCorrelatedErrorPerCall() throws {
    var buffer = StreamedToolCalls()
    for (index, name, args) in [(0, "save", "{}"), (1, "lookup", "{"), (2, "unknown", "{}")] {
        _ = try buffer.append(["index": index, "id": "id-\(index)", "function": ["name": name, "arguments": args]])
    }
    let calls = try buffer.checkedBatch(allowed: ["save", "lookup"])
    #expect(calls.map(\.id) == ["id-0", "id-1", "id-2"])
    #expect(calls[0].rejection?.contains("Not executed") == true)
    #expect(calls[1].rejection?.contains("JSON object") == true)
    #expect(calls[2].rejection?.contains("unavailable") == true)
    _ = try buffer.append(["index": 3, "id": "id-1", "function": ["name": "lookup"]])
    #expect(throws: (any Error).self) { try buffer.checkedBatch(allowed: ["save", "lookup"]) }
}
