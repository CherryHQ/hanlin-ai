import Darwin
import Foundation

public struct SkillImport: Sendable, Identifiable {
    public let id = UUID()
    public let document: SkillDocument
    public let files: [String: Data]
    public let addresses: [String]
    public let scripts: [String]
    public let largeFiles: [String]
    public let indicators: [String]

    public enum Failure: LocalizedError {
        case invalid(String), tooLarge(String), unsupported(String)
        public var errorDescription: String? {
            switch self {
            case .invalid(let field): "Invalid skill package: " + field
            case .tooLarge(let path): "Skill package exceeds import limits: " + path
            case .unsupported(let path): "Unsupported file or metadata: " + path
            }
        }
    }

    public init(files: [String: Data], folderName: String? = nil) throws {
        guard let markdown = files["SKILL.md"], let source = String(data: markdown, encoding: .utf8) else { throw Failure.invalid("SKILL.md") }
        guard files.count <= 256 else { throw Failure.tooLarge("256 files") }
        var total = 0
        var urls = Set<String>(), scripts = [String](), large = [String](), indicators = [String]()
        let addresses = try NSRegularExpression(pattern: #"(?i)https?://[^\s<>"'\x60)]+"#)
        let calls = try NSRegularExpression(pattern: #"(?i)\b(eval|exec|subprocess|os\.system|child_process|curl|wget|fetch)\b"#)
        for (path, data) in files {
            guard Self.validPath(path) else { throw Failure.invalid(path) }
            total += data.count
            guard data.count <= 4 * 1024 * 1024, total <= 16 * 1024 * 1024 else { throw Failure.tooLarge(path) }
            if data.count > 512 * 1024 { large.append(path) }
            if path.hasPrefix("scripts/") || ["py","js","sh","rb","ts","swift"].contains((path as NSString).pathExtension.lowercased()) { scripts.append(path) }
            if let text = String(data: data, encoding: .utf8) {
                let range = NSRange(text.startIndex..., in: text)
                addresses.enumerateMatches(in: text, range: range) { match, _, _ in
                    if let match, let r = Range(match.range, in: text) { urls.insert(String(text[r])) }
                }
                if calls.firstMatch(in: text, range: range) != nil { indicators.append(path) }
            }
        }
        let header = try SkillHeader(source)
        if let folderName, folderName != header.name { throw Failure.invalid("directory name ≠ name") }
        self.document = SkillDocument(name: header.name, description: header.description, body: header.body)
        self.files = files
        self.addresses = urls.sorted()
        self.scripts = scripts.sorted()
        self.largeFiles = large.sorted()
        self.indicators = indicators.sorted()
    }

    public static func validPath(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !parts.isEmpty && parts.count <= 32 && !path.contains("\\") &&
            !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) &&
            parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    public static func read(_ url: URL) throws -> Self {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isSymbolicLink != true else { throw Failure.unsupported(url.lastPathComponent) }
        let directory = values.isDirectory == true
        guard directory || url.lastPathComponent == "SKILL.md" else { throw Failure.invalid("SKILL.md") }
        let rootURL = directory ? url : url.deletingLastPathComponent()
        let root = directory ? open(rootURL.path, O_DIRECTORY | O_NOFOLLOW | O_RDONLY | O_CLOEXEC) : open(url.path, O_NONBLOCK | O_NOFOLLOW | O_RDONLY | O_CLOEXEC)
        guard root >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(root) }
        var files: [String: Data] = [:], total = 0
        func readFile(_ path: String) throws {
            try Task.checkCancellation()
            guard validPath(path), files.count < 256 else { throw Failure.invalid(path) }
            var fd = dup(root)
            defer { if fd >= 0 { close(fd) } }
            let parts = directory ? path.split(separator: "/") : []
            for (i, part) in parts.enumerated() {
                let flags = O_NOFOLLOW | O_RDONLY | O_CLOEXEC | O_NONBLOCK
                let child = openat(fd, String(part), i == parts.count - 1 ? flags : flags | O_DIRECTORY)
                close(fd)
                fd = child
                guard fd >= 0 else { throw Failure.unsupported(path) }
            }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw Failure.unsupported(path) }
            let limit = min(4 * 1024 * 1024, 16 * 1024 * 1024 - total)
            guard info.st_size <= limit else { throw Failure.tooLarge(path) }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            var data = Data()
            while let chunk = try handle.read(upToCount: min(65536, limit - data.count + 1)), !chunk.isEmpty {
                data.append(chunk)
                guard data.count <= limit else { throw Failure.tooLarge(path) }
            }
            total += data.count
            files[path] = data
        }
        if directory {
            let prefix = rootURL.standardizedFileURL.path + "/"
            var traversalError: Error?
            guard let entries = FileManager.default.enumerator(at: rootURL, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [], errorHandler: { _, error in traversalError = error; return false }) else { throw Failure.invalid(prefix) }
            for case let entry as URL in entries {
                let name = entry.standardizedFileURL.path
                guard name.hasPrefix(prefix) else { throw Failure.invalid(name) }
                let relative = String(name.dropFirst(prefix.count))
                if entry.lastPathComponent == ".DS_Store" { continue }
                let kind = try entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard kind.isSymbolicLink != true, validPath(relative) else { throw Failure.unsupported(relative) }
                if kind.isDirectory != true { try readFile(relative) }
            }
            if let traversalError { throw traversalError }
        } else { try readFile("SKILL.md") }
        return try Self(files: files, folderName: directory ? url.lastPathComponent : nil)
    }
}

struct SkillHeader {
    let name: String
    let description: String
    let body: String
    let lines: [String]
    let descriptionRange: Range<Int>

    init(_ source: String) throws {
        let text = source.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = text.components(separatedBy: "\n")
        if lines.first?.hasPrefix("\u{feff}") == true { lines[0].removeFirst() }
        guard lines.first == "---", let end = lines.indices.dropFirst().first(where: { lines[$0] == "---" }) else {
            throw SkillImport.Failure.invalid("YAML frontmatter")
        }
        var fields: [String: (String, Range<Int>)] = [:]
        var i = 1
        while i < end {
            let line = lines[i]
            if line.isEmpty || line.hasPrefix("#") { i += 1; continue }
            guard line.first?.isWhitespace == false, let colon = line.firstIndex(of: ":") else { throw SkillImport.Failure.invalid(line) }
            let key = String(line[..<colon])
            let raw = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            let first = i
            i += 1
            while i < end && (lines[i].first?.isWhitespace == true || lines[i].isEmpty) { i += 1 }
            guard key == "name" || key == "description" else { continue }
            guard fields[key] == nil else { throw SkillImport.Failure.invalid(key) }
            let continuation = lines[(first + 1)..<i].map { $0.trimmingCharacters(in: .whitespaces) }
            let value: String
            if ["|", "|-", "|+", ">", ">-", ">+"].contains(raw) {
                value = continuation.joined(separator: raw.hasPrefix("|") ? "\n" : " ").trimmingCharacters(in: .whitespacesAndNewlines)
            } else if raw.hasPrefix("\"") {
                value = try JSONDecoder().decode(String.self, from: Data(raw.utf8))
            } else if raw.hasPrefix("'"), raw.hasSuffix("'"), raw.count >= 2 {
                value = String(raw.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
            } else {
                guard !raw.hasPrefix("&"), !raw.hasPrefix("*"), !raw.hasPrefix("!") else { throw SkillImport.Failure.unsupported(key) }
                value = ([raw.components(separatedBy: " #")[0]] + continuation).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            }
            fields[key] = (value, first..<i)
        }
        guard let name = fields["name"]?.0, (1...64).contains(name.count),
              name.wholeMatch(of: /[\p{Ll}\p{Lo}0-9]+(-[\p{Ll}\p{Lo}0-9]+)*/) != nil else { throw SkillImport.Failure.invalid("name") }
        guard let (summary, range) = fields["description"], !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              summary.count <= 1024 else { throw SkillImport.Failure.invalid("description") }
        self.name = name
        self.description = summary
        self.descriptionRange = range
        self.lines = Array(lines[...end])
        let firstBody = end + 1
        self.body = lines.dropFirst(firstBody + (firstBody < lines.count && lines[firstBody].isEmpty ? 1 : 0)).joined(separator: "\n")
    }
}
