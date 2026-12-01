import Foundation

/// Writes classic ZIP archives with stored entries and UTF-8 filenames.
struct ZipWriter {
    private var body = Data()
    private var directory = Data()
    private var names: Set<String> = []
    mutating func add(_ path: String, content: String) throws {
        let name = Data(path.utf8)
        let bytes = Data(content.utf8)
        guard !name.isEmpty, let length = UInt16(exactly: name.count), let size = UInt32(exactly: bytes.count),
              let offset = UInt32(exactly: body.count), names.count < Int(UInt16.max),
              !names.contains(path) else { throw CocoaError(.fileWriteInvalidFileName) }
        names.insert(path)
        let crc = ZipChecksum.crc32(bytes)
        var fields = Data()
        for field: UInt16 in [20, 0x800, 0, 0, 0x21] { fields.put(field) }
        for field in [crc, size, size] { fields.put(field) }
        fields.put(length)
        fields.put(UInt16(0))
        body.put(UInt32(0x04034b50))
        body.append(fields)
        body.append(name)
        body.append(bytes)
        directory.put(UInt32(0x02014b50))
        directory.put(UInt16(20))
        directory.append(fields)
        for _ in 0..<3 { directory.put(UInt16(0)) }
        directory.put(UInt32(0))
        directory.put(offset)
        directory.append(name)
    }

    func finish() throws -> Data {
        guard let offset = UInt32(exactly: body.count), let size = UInt32(exactly: directory.count),
              let count = UInt16(exactly: names.count) else { throw CocoaError(.fileWriteOutOfSpace) }
        var result = body
        result.append(directory)
        result.put(UInt32(0x06054b50))
        for field: UInt16 in [0, 0, count, count] { result.put(field) }
        result.put(size)
        result.put(offset)
        result.put(UInt16(0))
        return result
    }
}

private extension Data {
    mutating func put<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
}

enum ZipChecksum {
    private static let crcTable: [UInt32] = (0..<256).map {
        var value = UInt32($0)
        for _ in 0..<8 { value = (value >> 1) ^ (value & 1 == 1 ? 0xedb88320 : 0) }
        return value
    }

    static func crc32(_ bytes: Data) -> UInt32 {
        ~bytes.reduce(UInt32.max) { ($0 >> 8) ^ Self.crcTable[Int(($0 ^ UInt32($1)) & 255)] }
    }
}
