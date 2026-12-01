import Foundation
import Testing
import HLModels

@Test func boundedSectionsPreserveLongUnicodeLinesAndHeadings() {
    let long = String(repeating: "🧑🏽‍💻", count: 2400)
    let parts = KnowledgeSegments.split("# Topic\n" + long)
    #expect(parts.count == 3 && parts.allSatisfy { $0.count <= 1000 && $0.hasPrefix("# Topic\n") })
    #expect(parts.map { String($0.dropFirst(8)) }.joined() == long)
    let header = "#" + String(repeating: "a", count: 1100)
    #expect(KnowledgeSegments.split(header).joined() == header)
    let a = String(repeating: "a", count: 920), b = String(repeating: "b", count: 950)
    #expect(KnowledgeSegments.split(a + "\n" + b) == [a, b])
}

@Test func storedVectorsUseCompleteNativeFloatsAndRejectInvalidCandidates() throws {
    let query = try #require(Embeddings.Query([1, 0]))
    let bytes = [Float(1), 0].withUnsafeBytes { Data($0) }
    #expect(Embeddings.decodeStoredVector(bytes) == [1, 0])
    #expect(Embeddings.decodeStoredVector(Data()) == nil && Embeddings.decodeStoredVector(bytes.dropLast()) == nil)
    #expect(query.score([1, 0]) == 1 && query.score([-1, 0]) == -1)
    for row: [Float] in [[1], [1,0,0], [0,0], [.nan,2], [.infinity,0]] {
        #expect(query.score(row) == nil)
    }
}

@Test func embeddingBatchOrdersByInputIndexOrAcceptsUnindexedLegacyResults() throws {
    func decode(_ rows: String) throws -> [[Float]] {
        try EmbeddingBatch.decode(Data(("{\"data\":[" + rows + "]}").utf8), count: 2)
    }
    #expect(try decode(#"{"index":1,"embedding":[2]},{"index":0,"embedding":[1]}"#) == [[1],[2]])
    #expect(try decode(#"{"embedding":[1]},{"embedding":[2]}"#) == [[1],[2]])
    for bad in [#"{"index":0,"embedding":[1]},{"index":0,"embedding":[2]}"#,
                #"{"index":1,"embedding":[1]},{"embedding":[2]}"#,
                #"{"embedding":[1,2]},{"embedding":[2]}"#, #"{"embedding":[1]},{"embedding":[0]}"#,
                #"{"embedding":[1]}"#] {
        #expect(throws: (any Error).self) { try decode(bad) }
    }
}
