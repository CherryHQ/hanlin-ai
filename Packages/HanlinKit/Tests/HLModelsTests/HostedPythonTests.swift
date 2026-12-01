import Foundation
import Testing
@testable import HLModels

@Test func readsExecutionLogsOnly() throws {
    let response = Data(#"{"output":[{"type":"message"},{"type":"code_interpreter_call","code":"print(42)","status":"completed","outputs":[{"type":"logs","logs":"42"}]}]}"#.utf8)
    let result = try HostedPython.parse(response, expectedCode: "print(42)")
    #expect(result.output == "42")
    #expect(!result.hasError)
    #expect(throws: HostedPython.Failure.self) {
        try HostedPython.parse(response, expectedCode: "print(99)")
    }
}

@Test func rejectsTextResponseWithoutToolResult() {
    #expect(throws: HostedPython.Failure.self) {
        try HostedPython.parse(Data(#"{"output":[{"type":"message"}]}"#.utf8), expectedCode: "pass")
    }
}
