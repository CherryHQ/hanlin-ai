import Foundation

/// A snapshot of an installed script and the package files visible to its isolated worker.
public struct SkillScript: Equatable, Sendable {
    public let path: String
    public let arguments: [String]
    public let files: [String: Data]
    public let source: String
    public let language: RunWorkspace.Language

    public init?(path: String, arguments: [String], files: [String: Data]) {
        func valid(_ path: String) -> Bool {
            !path.contains("\\") && !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
                && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
        }
        guard path.hasPrefix("scripts/"), files.keys.allSatisfy(valid),
              let bytes = files[path], let source = String(data: bytes, encoding: .utf8) else { return nil }
        switch (path as NSString).pathExtension.lowercased() {
        case "py": self.language = .python
        case "js": self.language = .javascript
        default: return nil
        }
        self.path = path
        self.arguments = arguments
        self.files = files
        self.source = source
    }

    @MainActor public func run() async throws -> CodeRuntimeOutput {
        try await WebWorkerRuntime.run(source, timeout: language == .python ? .seconds(30) : .seconds(10),
                                       python: language == .python, script: self)
    }
}
