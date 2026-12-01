import CryptoKit
import Darwin
import Foundation

public struct RunWorkspace: Sendable {
    public enum Language: String, Codable, Sendable {
        case javascript, python, sql
        var sourceName: String {
            switch self {
            case .javascript: "source.js"
            case .python: "source.py"
            case .sql: "source.sql"
            }
        }
    }

    public struct Input: Codable, Hashable, Sendable {
        public enum Format: String, Codable, Sendable { case csv, xlsx }
        public let id: UUID
        public let name: String
        public let format: Format
        fileprivate var filename: String { "input." + format.rawValue }
    }

    public struct Receipt: Codable, Hashable, Sendable {
        public let id: UUID
        public let language: Language
        public let isError: Bool
        public let hasPlot: Bool
        private let sourceDigest: Data

        fileprivate init(language: Language, source: String, isError: Bool, hasPlot: Bool) {
            self.id = UUID()
            self.language = language
            self.sourceDigest = Data(SHA256.hash(data: Data(source.utf8)))
            self.isError = isError
            self.hasPlot = hasPlot
        }

        public func matches(language: String, source: String) -> Bool {
            self.language.rawValue == language && sourceDigest == Data(SHA256.hash(data: Data(source.utf8)))
        }
    }

    public struct Result: Sendable {
        public let text: String
        public let png: Data?
        public var workbook: Data? = nil
    }

    public static let local = Self(documents: .documentsDirectory)
    private let documents: URL
    public init(documents: URL) { self.documents = documents }

    /// Publish the complete run with one rename. SwiftData stores only the receipt.
    public func save(language: Language, source: String, text: String, png: Data?, isError: Bool, input: Input? = nil, title: String? = nil, workbook: Data? = nil) async throws -> Receipt {
        try Task.checkCancellation()
        guard text.utf8.count <= 1024 * 1024, (png?.count ?? 0) <= 3 * 1024 * 1024, (workbook?.count ?? 0) <= 16 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        let receipt = Receipt(language: language, source: source, isError: isError, hasPlot: png != nil)
        try publish(receipt.id) { staging in
            try Data(source.utf8).write(to: staging.appending(component: language.sourceName), options: .completeFileProtection)
            try Data(text.utf8).write(to: staging.appending(component: "output.txt"), options: .completeFileProtection)
            try png?.write(to: staging.appending(component: "plot.png"), options: .completeFileProtection)
            try workbook?.write(to: staging.appending(component: "result.xlsx"), options: .completeFileProtection)
            if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                try Data(String(title.unicodeScalars.prefix(128)).utf8).write(to: staging.appending(component: "title.txt"), options: .completeFileProtection)
            }
            if let input {
                try JSONEncoder().encode(input).write(to: staging.appending(component: "input.json"), options: .completeFileProtection)
            }
        }
        NotificationCenter.default.post(name: Self.outputsChanged, object: nil)
        return receipt
    }

    public func saveToolOutput(_ text: String) async throws -> String {
        let id = UUID()
        try publish(id) { staging in
            try Data(text.utf8).write(to: staging.appending(component: "output.txt"), options: .completeFileProtection)
        }
        NotificationCenter.default.post(name: Self.outputsChanged, object: nil)
        return "Workspaces/\(id.uuidString)/output.txt"
    }

    public func saveInput(_ data: Data, name: String, format: Input.Format) async throws -> Input {
        guard data.count <= 8 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        let input = Input(id: UUID(), name: name, format: format)
        try publish(input.id) { staging in
            try data.write(to: staging.appending(component: input.filename), options: .completeFileProtection)
        }
        return input
    }

    public func loadInput(_ input: Input) async throws -> Data {
        try withRun(input.id) { try read(input.filename, in: $0, limit: 8 * 1024 * 1024) }
    }

    public func load(_ receipt: Receipt) async throws -> Result {
        try Task.checkCancellation()
        return try withRun(receipt.id) { run in
            let text = try read("output.txt", in: run, limit: 1024 * 1024)
            guard let output = String(data: text, encoding: .utf8) else { throw CocoaError(.fileReadCorruptFile) }
            let plot = receipt.hasPlot ? try read("plot.png", in: run, limit: 3 * 1024 * 1024) : nil
            return try Result(text: output, png: plot, workbook: loadWorkbook(in: run))
        }
    }

    public func plot(_ receipt: Receipt) async throws -> Data? {
        guard receipt.hasPlot else { return nil }
        return try withRun(receipt.id) { try read("plot.png", in: $0, limit: 3 * 1024 * 1024) }
    }

    public static let outputsChanged = Notification.Name("HanlinWorkspaceOutputsChanged")

    public struct Output: Identifiable, Hashable, Sendable {
        public let id: UUID
        public let title: String?
        public let language: Language?
        public let modified: Date
    }

    /// Discover already published runs, including directories written by previous app versions.
    public func outputs() async throws -> [Output] {
        do {
            return try withWorkspaceRoot(create: false) { root in
                let copy = dup(root)
                guard copy >= 0 else { throw Self.posixError() }
                guard let entries = fdopendir(copy) else { let error = Self.posixError(); close(copy); throw error }
                defer { closedir(entries) }
                var found: [Output] = []
                while true {
                    try Task.checkCancellation()
                    errno = 0
                    guard let entry = readdir(entries) else {
                        if errno != 0 { throw Self.posixError() }
                        break
                    }
                    let name = withUnsafeBytes(of: entry.pointee.d_name) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
                    guard let id = UUID(uuidString: name), id.uuidString == name else { continue }
                    let run = openat(root, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                    guard run >= 0 else {
                        if [ENOENT, ENOTDIR, ELOOP].contains(errno) { continue }
                        throw Self.posixError()
                    }
                    defer { close(run) }
                    guard let info = try regularFile("output.txt", in: run) else { continue }
                    let language = try [Language.python, .javascript, .sql].first { try regularFile($0.sourceName, in: run) != nil }
                    let title = (try? read("title.txt", in: run, limit: 512)).flatMap { String(data: $0, encoding: .utf8) }
                    found.append(Output(id: id, title: title, language: language, modified: Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec))))
                }
                return found.sorted { $0.modified == $1.modified ? $0.id.uuidString < $1.id.uuidString : $0.modified > $1.modified }
            }
        } catch let error as POSIXError where error.code == .ENOENT { return [] }
    }

    public func openOutput(_ id: UUID) async throws -> Result {
        try withRun(id) { run in
            let data = try read("output.txt", in: run, limit: 16 * 1024 * 1024)
            guard let text = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadCorruptFile) }
            let plot = try regularFile("plot.png", in: run) == nil ? nil : read("plot.png", in: run, limit: 3 * 1024 * 1024)
            return try Result(text: text, png: plot, workbook: loadWorkbook(in: run))
        }
    }

    private func loadWorkbook(in directory: Int32) throws -> Data? {
        try regularFile("result.xlsx", in: directory) == nil ? nil : read("result.xlsx", in: directory, limit: 16 * 1024 * 1024)
    }

    private func regularFile(_ name: String, in directory: Int32) throws -> stat? {
        var info = stat()
        guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return nil }
            throw Self.posixError()
        }
        return info.st_mode & S_IFMT == S_IFREG ? info : nil
    }

    private func publish(_ id: UUID, write: (URL) throws -> Void) throws {
        try Task.checkCancellation()
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appending(component: UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        try write(staging)
        try Task.checkCancellation()
        try withWorkspaceRoot(create: true) { root in
            guard renameat(AT_FDCWD, staging.path, root, id.uuidString) == 0 else { throw Self.posixError() }
        }
    }

    private func withRun<T>(_ id: UUID, _ body: (Int32) throws -> T) throws -> T {
        try Task.checkCancellation()
        return try withWorkspaceRoot(create: false) { root in
            let run = openat(root, id.uuidString, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard run >= 0 else { throw Self.posixError() }
            defer { close(run) }
            return try body(run)
        }
    }

    private func withWorkspaceRoot<T>(create: Bool, _ body: (Int32) throws -> T) throws -> T {
        let base = open(documents.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard base >= 0 else { throw Self.posixError() }
        defer { close(base) }
        if create && mkdirat(base, "Workspaces", 0o700) != 0 && errno != EEXIST { throw Self.posixError() }
        let root = openat(base, "Workspaces", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { throw Self.posixError() }
        defer { close(root) }
        return try body(root)
    }

    private func read(_ name: String, in directory: Int32, limit: Int) throws -> Data {
        let fd = openat(directory, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Self.posixError() }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw CocoaError(.fileReadCorruptFile) }
        guard info.st_size <= limit else { throw CocoaError(.fileReadTooLarge) }
        var data = Data()
        while let chunk = try file.read(upToCount: min(65536, limit - data.count + 1)), !chunk.isEmpty {
            try Task.checkCancellation()
            data.append(chunk)
            guard data.count <= limit else { throw CocoaError(.fileReadTooLarge) }
        }
        return data
    }

    private static func posixError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
