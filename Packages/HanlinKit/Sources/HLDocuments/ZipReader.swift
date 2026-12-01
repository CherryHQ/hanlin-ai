import Compression
import CoreFoundation
import Foundation

/// Classic single-volume ZIP. Reads members into memory without extracting paths to disk.
public struct ZipReader {
    public enum Kind { case file, directory, symlink }
    public struct Entry {
        public let path: String
        public let type: Kind
        public let uncompressedSize: Int
        fileprivate let checksum: UInt32
        fileprivate let method: Int
        fileprivate let range: Range<Int>
    }

    private let bytes: Data
    public let entries: [Entry]
    private let index: [String: Int]

    public init(url: URL) throws { try self.init(data: Data(contentsOf: url, options: .mappedIfSafe)) }

    public init(data: Data) throws {
        let bytes = data.startIndex == 0 ? data : Data(data)
        func word(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
        func long(_ i: Int) -> Int { word(i) | word(i + 2) << 16 }
        let invalid = CocoaError(.fileReadCorruptFile)
        guard bytes.count >= 22 else { throw invalid }
        let lower = max(0, bytes.count - 65557)
        guard let end = stride(from: bytes.count - 22, through: lower, by: -1).first(where: {
            long($0) == 0x06054b50 && $0 + 22 + word($0 + 20) == bytes.count
        }), word(end + 4) == 0, word(end + 6) == 0, word(end + 8) == word(end + 10),
            word(end + 10) < 65535 else { throw invalid }
        let directory = long(end + 16)
        guard directory + long(end + 12) == end else { throw invalid }
        var entries: [Entry] = []
        var index: [String: Int] = [:]
        var cursor = directory
        for _ in 0..<word(end + 10) {
            try Task.checkCancellation()
            guard cursor + 46 <= end, long(cursor) == 0x02014b50, word(cursor + 34) == 0 else { throw invalid }
            let flags = word(cursor + 8), method = word(cursor + 10)
            let crc = long(cursor + 16), compressed = long(cursor + 20), size = long(cursor + 24)
            let nameLength = word(cursor + 28), local = long(cursor + 42)
            let nameStart = cursor + 46, nameEnd = nameStart + nameLength
            let next = nameEnd + word(cursor + 30) + word(cursor + 32)
            guard next <= end, nameLength > 0, flags & ~0x080e == 0, [0, 8].contains(method),
                  size < Int(UInt32.max), local + 30 <= directory, long(local) == 0x04034b50,
                  word(local + 6) == flags, word(local + 8) == method, word(local + 26) == nameLength else { throw invalid }
            let start = local + 30 + nameLength + word(local + 28)
            guard start + compressed <= directory,
                  bytes[nameStart..<nameEnd] == bytes[(local + 30)..<(local + 30 + nameLength)],
                  method != 0 || size == compressed else { throw invalid }
            if flags & 8 == 0 {
                guard long(local + 14) == crc, long(local + 18) == compressed, long(local + 22) == size else { throw invalid }
            }
            let raw = bytes[nameStart..<nameEnd]
            let legacy = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue)))
            guard let path = String(data: raw, encoding: .utf8) ?? (flags & 0x800 == 0 ? String(data: raw, encoding: legacy) : nil),
                  !path.utf8.contains(0), index[path] == nil else { throw invalid }
            let attributes = long(cursor + 38)
            let mode = (attributes >> 16) & 0xf000
            let type: Kind = mode == 0xa000 ? .symlink : (path.hasSuffix("/") || mode == 0x4000 || attributes & 0x10 != 0 ? .directory : .file)
            index[path] = entries.count
            entries.append(Entry(path: path, type: type, uncompressedSize: size, checksum: UInt32(crc),
                                 method: method, range: start..<(start + compressed)))
            cursor = next
        }
        guard cursor == end else { throw invalid }
        self.bytes = bytes
        self.entries = entries
        self.index = index
    }

    public func partData(_ path: String, limit: Int = 128 * 1024 * 1024) throws -> Data {
        guard let position = index[path], entries[position].type == .file else { throw CocoaError(.fileReadCorruptFile) }
        let entry = entries[position]
        guard entry.uncompressedSize <= limit else { throw CocoaError(.fileReadTooLarge) }
        try Task.checkCancellation()
        let data = entry.method == 0 ? bytes.subdata(in: entry.range) : try inflate(entry)
        guard ZipChecksum.crc32(data) == entry.checksum else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }

    private func inflate(_ entry: Entry) throws -> Data {
        let invalid = CocoaError(.fileReadCorruptFile)
        guard !entry.range.isEmpty else { throw invalid }
        return try bytes.withUnsafeBytes { raw in
            let source = raw.bindMemory(to: UInt8.self).baseAddress!.advanced(by: entry.range.lowerBound)
            let chunk = UnsafeMutablePointer<UInt8>.allocate(capacity: 65536)
            defer { chunk.deallocate() }
            var stream = compression_stream(dst_ptr: chunk, dst_size: 65536, src_ptr: source,
                                            src_size: entry.range.count, state: nil)
            guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { throw invalid }
            defer { compression_stream_destroy(&stream) }
            stream.src_ptr = source
            stream.src_size = entry.range.count
            var output = Data()
            while true {
                try Task.checkCancellation()
                stream.dst_ptr = chunk
                stream.dst_size = 65536
                let before = stream.src_size
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let written = 65536 - stream.dst_size
                guard status != COMPRESSION_STATUS_ERROR, written <= entry.uncompressedSize - output.count else { throw invalid }
                output.append(chunk, count: written)
                if status == COMPRESSION_STATUS_END {
                    guard stream.src_size == 0, output.count == entry.uncompressedSize else { throw invalid }
                    return output
                }
                guard written > 0 || stream.src_size < before else { throw invalid }
            }
        }
    }
}
