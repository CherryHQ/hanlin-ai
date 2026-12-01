import Foundation
import Testing
import HLRuntime

@Test @MainActor func offlinePythonRunsStandardLibrary() async throws {
    let result = try await PythonRuntime.run("import statistics\nprint('本地', statistics.median([1, 4, 9]))")
    #expect(!result.isError, "\(result.text)")
    #expect(result.text == "本地 4")
}

@Test @MainActor func bundledAnalysisLibrariesRunAndRenderPNG() async throws {
    let result = try await PythonRuntime.run("""
        import numpy as np
        import pandas as pd
        import matplotlib.pyplot as plt
        series = pd.Series(np.array([2, 4, 6]))
        plt.plot(series)
        print(int(series.sum()))
        """, timeout: .seconds(90))
    #expect(!result.isError, "\(result.text)")
    #expect(result.text == "12")
    #expect(result.imageData?.prefix(8) == Data([137, 80, 78, 71, 13, 10, 26, 10]))
}

@Test @MainActor func pythonErrorsAndOfflineNetworkPolicy() async throws {
    let result = try await PythonRuntime.run("""
        from js import fetch
        try:
            await fetch("data:text/plain,fixture")
            print("unexpected access")
        except Exception:
            print("offline")
        raise ValueError("fixture")
        """)
    #expect(result.isError)
    #expect(result.text.contains("offline") && !result.text.contains("unexpected access\n"))
    #expect(result.text.contains("ValueError: fixture"))
}

@Test @MainActor func pythonTimeoutHasItsOwnExecutionBudget() async throws {
    do {
        _ = try await PythonRuntime.run("while True: pass", timeout: .milliseconds(250))
        Issue.record("Infinite Python program unexpectedly finished")
    } catch let error as URLError {
        #expect(error.code == .timedOut)
    }
}
