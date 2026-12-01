import Foundation
import NaturalLanguage
import Testing
import HLModels

@Test func generationRowsRoundTripAndFailedReplacementKeepsPublishedMatrix() throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let cache = KnowledgeVectorFile(directory: directory)
    let id = UUID()
    try cache.save([[1, 2], [3, 4]], id: id)
    #expect(throws: (any Error).self) { try cache.save([[0, 0]], id: id) }
    let matrix = try cache.load(id)
    #expect(matrix.count == 2 && matrix.dimension == 2 && matrix.row(1) == [3, 4])
    #expect(matrix.row(-1) == nil && matrix.row(2) == nil)
    try Data([0xff, 0xff, 0xff, 0xff, 2, 0, 0, 0]).write(to: directory.appending(component: id.uuidString))
    #expect(throws: (any Error).self) { try cache.load(id) }
    cache.discard(id)
    #expect(!cache.exists(id))
}

@available(macOS 14, iOS 17, *)
@Test func installedContextModelEncodesDocumentAndQueryInTheSameSpace() async throws {
    guard let system = NLContextualEmbedding(language: .english), system.hasAvailableAssets else { return }
    let text = "A bicycle is a vehicle with two wheels."
    let vectors = try await DeviceKnowledgeEmbedding.vectors([text, text], model: system.modelIdentifier)
    let query = try #require(Embeddings.Query(vectors[0]))
    #expect(vectors.count == 2 && vectors[1].count == system.dimension)
    #expect(try #require(query.score(vectors[1])) > 0.999)
}

@Test func matrixRejectsForeignGenerationAndSameSizeCorruptionButReadsLegacyRows() throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let cache = KnowledgeVectorFile(directory: directory)
    let id = UUID(), other = UUID()
    try cache.save([[1, -1]], id: id)
    let file = directory.appending(component: id.uuidString)
    var bytes = try Data(contentsOf: file)
    try bytes.write(to: directory.appending(component: other.uuidString))
    #expect(throws: (any Error).self) { try cache.load(other) }
    bytes[32] ^= 1
    try bytes.write(to: file)
    #expect(throws: (any Error).self) { try cache.load(id) }
    var legacy = Data([2,0,0,0,1,0,0,0])
    [Float(1), -1].withUnsafeBytes { legacy.append(contentsOf: $0) }
    try legacy.write(to: file)
    #expect(try cache.load(id).row(0) == [1,-1])
}
