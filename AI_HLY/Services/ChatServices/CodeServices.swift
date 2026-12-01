import Foundation
import HLRuntime

enum CodeExecutor {
    static func runPython(code: String, saveToWorkspace: Bool = false) async throws -> CodeBlock {
        let result = try await PythonRuntime.run(code)
        return try await resultBlock(result, language: .python, source: code, persist: saveToWorkspace)
    }

    static func resultBlock(_ result: CodeRuntimeOutput, language: RunWorkspace.Language, source: String, persist: Bool) async throws -> CodeBlock {
        let output = result.text.isEmpty && !result.isError
            ? String(localized: "执行完成，无文本输出") : result.text
        var block = CodeBlock(codeType: language.rawValue, code: source, output: output, hasError: result.isError, plotPNG: result.imageData)
        if persist {
            do {
                block.workspace = try await RunWorkspace.local.save(language: language, source: source, text: output,
                    png: result.imageData, isError: result.isError)
                block.plotPNG = nil
            } catch {
                try Task.checkCancellation()
                block.output += "\n" + String(localized: "保存失败") + " · " + error.localizedDescription
            }
        }
        return block
    }
}
