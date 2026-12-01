import Foundation
import CryptoKit

/// One immutable generation per document. The cache can be reconstructed from synchronized chunk text.
public struct KnowledgeVectorFile: Sendable {
    public static let local = Self(directory: URL.cachesDirectory.appending(component: "HanlinKnowledgeVectors"))
    private static let tag = Data([0, 0, 0, 0, 72, 75, 86, 50])
    private let directory: URL
    public init(directory: URL) { self.directory = directory }

    private func url(_ id: UUID) -> URL { directory.appending(component: id.uuidString) }

    public struct Matrix: Sendable {
        fileprivate let bytes: Data
        fileprivate let rowOffset: Int
        public let dimension: Int
        public let count: Int
        public func row(_ index: Int) -> [Float]? {
            guard (0..<count).contains(index) else { return nil }
            let start = rowOffset + index * dimension * 4
            return Embeddings.decodeStoredVector(bytes[start..<start + dimension * 4])
        }
    }

    public func load(_ id: UUID) throws -> Matrix {
        let bytes = try Data(contentsOf: url(id), options: .mappedIfSafe)
        guard bytes.count >= 8 else { throw CocoaError(.fileReadCorruptFile) }
        // V1 starts with a positive dimension. V2 starts with a zero word and a format tag.
        let versioned = bytes.starts(with: Self.tag)
        let header = versioned ? 24 : 0
        let rowOffset = header + 8
        let end = bytes.count - (versioned ? SHA256.Digest.byteCount : 0)
        guard end >= rowOffset else { throw CocoaError(.fileReadCorruptFile) }
        if versioned {
            let identifier = withUnsafeBytes(of: id.uuid) { Data($0) }
            guard bytes[8..<24] == identifier, SHA256.hash(data: bytes[..<end]).elementsEqual(bytes[end...]) else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        let (dimension, count) = bytes.withUnsafeBytes { raw in
            (Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: header, as: UInt32.self))),
             Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: header + 4, as: UInt32.self))))
        }
        guard dimension > 0, count > 0, (end - rowOffset) % (dimension * 4) == 0,
              (end - rowOffset) / (dimension * 4) == count else { throw CocoaError(.fileReadCorruptFile) }
        return Matrix(bytes: bytes, rowOffset: rowOffset, dimension: dimension, count: count)
    }

    public func save(_ rows: [[Float]], id: UUID) throws {
        guard let dimension = rows.first?.count, dimension > 0, let width = UInt32(exactly: dimension),
              let count = UInt32(exactly: rows.count) else { throw CocoaError(.fileWriteUnknown) }
        var data = Self.tag
        withUnsafeBytes(of: id.uuid) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: width.littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: count.littleEndian) { data.append(contentsOf: $0) }
        for row in rows {
            try Task.checkCancellation()
            guard row.count == dimension, Embeddings.Query(row) != nil else { throw CocoaError(.fileWriteUnknown) }
            row.withUnsafeBytes { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: SHA256.hash(data: data))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url(id), options: [.atomic, .completeFileProtection])
    }

    public func exists(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: url(id).path) }
    public func discard(_ id: UUID) { try? FileManager.default.removeItem(at: url(id)) }
}
