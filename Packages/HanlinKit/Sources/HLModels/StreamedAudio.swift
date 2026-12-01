import Foundation

/// Streaming Chat audio can split a Base64 quartet across events or pad each frame separately.
public struct StreamedAudio {
    private var pending = Data()
    private var pcm = Data()
    public init() {}

    public mutating func append(_ fragment: String) throws {
        pending.append(contentsOf: fragment.utf8)
        let length = pending.count / 4 * 4
        guard length > 0 else { return }
        guard let bytes = Data(base64Encoded: pending.prefix(length)) else { throw URLError(.cannotDecodeContentData) }
        pcm.append(bytes)
        pending = Data(pending.dropFirst(length))
    }

    public func waveFile() throws -> Data? {
        guard pending.isEmpty, pcm.count.isMultiple(of: 2), pcm.count <= Int(UInt32.max) - 36 else {
            throw URLError(.cannotDecodeContentData)
        }
        guard !pcm.isEmpty else { return nil }
        var data = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        append(UInt32(36 + pcm.count))
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(24_000))
        append(UInt32(48_000))
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: "data".utf8)
        append(UInt32(pcm.count))
        data.append(pcm)
        return data
    }
}
