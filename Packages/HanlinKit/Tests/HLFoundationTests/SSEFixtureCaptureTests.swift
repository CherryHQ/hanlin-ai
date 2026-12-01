import Foundation
import Testing
import HLFoundation

@Test func earlyProtocolFinishFlushesEveryConsumedByteOnce() throws {
    let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    for completed in [true, false] {
        let input = Data((completed ? "data:[DONE]\r\n\r\n" : "data:{\"partial\":").utf8)
        let capture = SSEFixtureCapture(directory: folder, limit: input.count)
        for byte in input { capture.append(byte) }
        let url = try #require(try capture.finish(completed: completed))
        #expect(url.lastPathComponent.hasSuffix(".incomplete.sse") == !completed)
        #expect(try Data(contentsOf: url) == input)
        capture.append(0)
        #expect(try capture.finish(completed: false) == nil)
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
}

@Test func oversizedWireCaptureLeavesNoTruncatedFixture() throws {
    let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let capture = SSEFixtureCapture(directory: folder, limit: 3)
    for byte in "abcd".utf8 { capture.append(byte) }
    #expect(try capture.finish(completed: true) == nil)
    #expect(!FileManager.default.fileExists(atPath: folder.path))
}
