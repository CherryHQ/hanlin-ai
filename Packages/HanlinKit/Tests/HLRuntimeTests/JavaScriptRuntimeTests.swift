import Foundation
import Testing
import HLRuntime

@Test @MainActor func localJavaScriptReturnsLogsAndAsyncValue() async throws {
    let result = try await JavaScriptRuntime.run("console.log('合计', 2 + 3); Promise.resolve([6, 7])")
    #expect(result.text == "合计 5\n[6,7]")
    #expect(!result.isError)
    let thrown = try await JavaScriptRuntime.run("console.log('开始'); throw new Error('fixture')")
    #expect(thrown.isError && thrown.text.contains("开始") && thrown.text.contains("fixture"))
}

@Test @MainActor func infiniteWorkerTimesOutAndNextRunHasFreshGlobals() async throws {
    await #expect(throws: URLError.self) {
        try await JavaScriptRuntime.run("self.previous = 3; while(true) {}", timeout: .seconds(2))
    }
    let result = try await JavaScriptRuntime.run("typeof previous")
    #expect(result.text == "undefined")
}

@Test @MainActor func runtimeHasNoDOMOrNativeBridgeAndDeniesNetwork() async throws {
    let result = try await JavaScriptRuntime.run("""
        (async () => {
            let blocked = false;
            try { await fetch('data:text/plain,fixture'); } catch { blocked = true; }
            return [typeof document, typeof webkit, blocked];
        })()
        """)
    #expect(result.text == #"["undefined","undefined",true]"#)
}

@Test @MainActor func cancellationEndsPendingPromiseAndOutputIsBounded() async throws {
    let task = Task { try await JavaScriptRuntime.run("new Promise(() => {})", timeout: .seconds(30)) }
    try await Task.sleep(for: .milliseconds(500))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    let result = try await JavaScriptRuntime.run("'x'.repeat(70000)")
    #expect(result.text.utf8.count == 65536)
    #expect(!result.isError)
}
