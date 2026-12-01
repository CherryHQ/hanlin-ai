import Foundation
import HLAgent
import HLDocuments

enum SkillPackageLoader {
    private static let archiveLimit = 24 * 1024 * 1024

    static func read(_ url: URL) throws -> SkillImport {
        let kind = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        if url.pathExtension.lowercased() != "zip" || kind.isRegularFile != true { return try SkillImport.read(url) }
        guard kind.isSymbolicLink != true else { throw SkillImport.Failure.unsupported(url.lastPathComponent) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: archiveLimit + 1) ?? Data()
        return try unpack(data)
    }

    static func download(_ source: SkillSource) async throws -> SkillImport {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: source.downloadURL, delegate: HTTPSRedirects())
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
        guard response.expectedContentLength <= Int64(archiveLimit) else { throw SkillImport.Failure.tooLarge("ZIP") }
        var data = Data()
        for try await byte in bytes {
            guard data.count < archiveLimit else { throw SkillImport.Failure.tooLarge("ZIP") }
            data.append(byte)
        }
        try Task.checkCancellation()
        if source.repositoryPath == nil && !data.starts(with: [0x50, 0x4b]) {
            return try SkillImport(files: ["SKILL.md": data])
        }
        return try unpack(data, repositoryPath: source.repositoryPath)
    }

    static func unpack(_ data: Data, repositoryPath: String? = nil) throws -> SkillImport {
        guard data.count <= archiveLimit else { throw SkillImport.Failure.tooLarge("ZIP") }
        let entriesArchive = try ZipReader(data: data)
        let entries = entriesArchive.entries
        var names = Set<String>()
        for entry in entries {
            let path = entry.type == .directory && entry.path.hasSuffix("/") ? String(entry.path.dropLast()) : entry.path
            guard SkillImport.validPath(path), names.insert(path).inserted else { throw SkillImport.Failure.invalid(path) }
        }
        let manifests = entries.filter { $0.type == .file && !$0.path.hasPrefix("__MACOSX/") && ($0.path as NSString).lastPathComponent == "SKILL.md" }
        let manifest: ZipReader.Entry
        if let repositoryPath {
            let relative = repositoryPath.isEmpty ? "SKILL.md" : repositoryPath + "/SKILL.md"
            let matches = manifests.filter { $0.path.split(separator: "/").dropFirst().joined(separator: "/") == relative }
            guard matches.count == 1, let match = matches.first else { throw SkillImport.Failure.invalid(relative) }
            manifest = match
        } else if let root = manifests.first(where: { $0.path == "SKILL.md" }) { manifest = root }
        else {
            guard manifests.count == 1, let match = manifests.first else { throw SkillImport.Failure.invalid("Select a single skill directory") }
            manifest = match
        }
        let prefix = String(manifest.path.dropLast("SKILL.md".count))
        var files: [String: Data] = [:], total = 0
        var directories = Set<String>()
        for entry in entries where entry.path.hasPrefix(prefix) {
            let relative = String(entry.path.dropFirst(prefix.count))
            guard !relative.isEmpty, !relative.hasPrefix("__MACOSX/"), (relative as NSString).lastPathComponent != ".DS_Store" else { continue }
            guard entry.type != .symlink else { throw SkillImport.Failure.unsupported(relative) }
            if entry.type == .directory {
                directories.insert(relative.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
                continue
            }
            let limit = min(4 * 1024 * 1024, 16 * 1024 * 1024 - total)
            guard files.count < 256, entry.uncompressedSize <= limit else { throw SkillImport.Failure.tooLarge(relative) }
            let content = try entriesArchive.partData(entry.path, limit: limit)
            files[relative] = content
            total += content.count
            var parent = (relative as NSString).deletingLastPathComponent
            while !parent.isEmpty {
                directories.insert(parent)
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        guard directories.isDisjoint(with: files.keys) else { throw SkillImport.Failure.invalid("file/directory conflict") }
        let folder: String? = repositoryPath?.isEmpty == true ? nil : prefix.split(separator: "/").last.map(String.init)
        return try SkillImport(files: files, folderName: folder)
    }


}

private final class HTTPSRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(SkillSource.accepts) == true ? request : nil)
    }
}
