import Foundation
import Testing
@testable import HLDocuments

// Produced by an independent ZIP implementation with data descriptors and an archive comment.
private let sample = Data(base64Encoded: "UEsDBBQACAgIAJ28eV0AAAAAAAAAAAAAAAAPAAAAbm90ZXMv6K+05piOLm1ky0jNyclXyBgliSABUEsHCMFIQlkMAAAALAEAAFBLAwQUAAgACACdvHldAAAAAAAAAAAAAAAABQAAAGVtcHR5AwBQSwcIAAAAAAIAAAAAAAAAUEsDBBQACAAAAAAAIQAAAAAAAAAAAAAAAAAFAAAAYWxpYXNub3Rlcy/or7TmmI4ubWRQSwcIbDf2Ew8AAAAPAAAAUEsBAhQDFAAICAgAnbx5XcFIQlkMAAAALAEAAA8AAAAAAAAAAAAAAIABAAAAAG5vdGVzL+ivtOaYji5tZFBLAQIUAxQACAAIAJ28eV0AAAAAAgAAAAAAAAAFAAAAAAAAAAAAAACAAUkAAABlbXB0eVBLAQIUAxQACAAAAAAAIQBsN/YTDwAAAA8AAAAFAAAAAAAAAAAAAAD/oX4AAABhbGlhc1BLBQYAAAAAAwADAKMAAADAAAAADwBhcmNoaXZlIGNvbW1lbnQ=")!

@Test func zipReaderHandlesDeflateDescriptorsEmptyMembersAndLinks() throws {
    let reader = try ZipReader(data: sample)
    #expect(reader.entries.count == 3)
    #expect(try reader.partData("notes/说明.md") == Data(String(repeating: "hello ", count: 50).utf8))
    #expect(try reader.partData("empty").isEmpty)
    #expect(throws: CocoaError.self) { try reader.partData("notes/说明.md", limit: 299) }
    #expect(throws: CocoaError.self) { try reader.partData("alias") }
}

@Test func zipReaderRejectsTruncationIncorrectCRCAndSize() throws {
    #expect(throws: CocoaError.self) { try ZipReader(data: sample.dropLast()) }
    let central = try #require(sample.range(of: Data([0x50,0x4b,1,2]))?.lowerBound)
    for field in [16, 24] {
        var damaged = sample
        damaged[central + field] ^= 1
        let reader = try ZipReader(data: damaged)
        #expect(throws: CocoaError.self) { try reader.partData("notes/说明.md") }
    }
}

@Test func nativeStoredArchiveRoundTrips() throws {
    var writer = ZipWriter()
    try writer.add("日本語", content: "你好")
    let reader = try ZipReader(data: writer.finish())
    #expect(try reader.partData("日本語") == Data("你好".utf8))
}
