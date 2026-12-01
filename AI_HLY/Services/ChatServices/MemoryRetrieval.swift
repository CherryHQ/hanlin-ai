import Foundation
import HLAgent
import NaturalLanguage
import SwiftData

enum MemoryRetrieval {
    private static let search: MemorySearch = {
        struct Configuration: Decodable {
            let stopWords: Set<String>
            let synonymMap: [String: [String]]
        }
        let config = Bundle.main.url(forResource: "memoryConfig", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode(Configuration.self, from: $0) }
        return MemorySearch(stopWords: config?.stopWords ?? [], synonyms: config?.synonymMap ?? [:])
    }()

    private final class SentenceVector {
        let values: [Double]
        let norm: Double
        init(_ values: [Double]) {
            self.values = values
            self.norm = sqrt(values.reduce(0) { $0 + $1 * $1 })
        }
    }

    // Cache only on this device. Edits naturally miss because the key includes the text.
    private static let vectors: NSCache<NSString, SentenceVector> = {
        let cache = NSCache<NSString, SentenceVector>()
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()

    static func recall(_ query: String, in context: ModelContext) throws -> String {
        guard try context.fetch(FetchDescriptor<UserInfo>()).first?.useMemory == true else { return "" }
        let memories = try context.fetch(FetchDescriptor<MemoryArchive>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)]))
            .filter { $0.content?.isEmpty == false }
        guard !memories.isEmpty else { return "" }
        let documents = memories.map { $0.content ?? "" }
        let language = NLLanguageRecognizer.dominantLanguage(for: query)
        let embedding = language.flatMap { NLEmbedding.sentenceEmbedding(for: $0) }
        let queryVector = embedding?.vector(for: query)
        let queryNorm = queryVector.map { sqrt($0.reduce(0) { $0 + $1 * $1 }) } ?? 0
        let ranked = search.rank(query: query, documents: documents) { index in
            guard queryNorm > 0, let queryVector, let embedding,
                  let language else { return nil }
            let text = documents[index]
            let key = (language.rawValue + "\n" + text) as NSString
            let vector: SentenceVector
            if let cached = vectors.object(forKey: key) { vector = cached }
            else {
                guard NLLanguageRecognizer.dominantLanguage(for: text) == language,
                      let values = embedding.vector(for: text) else { return nil }
                vector = SentenceVector(values)
                vectors.setObject(vector, forKey: key, cost: values.count * MemoryLayout<Double>.stride + text.utf8.count)
            }
            guard vector.norm > 0, vector.values.count == queryVector.count else { return nil }
            var dot = 0.0
            for i in queryVector.indices { dot += queryVector[i] * vector.values[i] }
            return dot / (queryNorm * vector.norm)
        }
        let selected = ranked.prefix(8)
        let now = Date()
        for index in selected { memories[index].lastUsedAt = now }
        if !selected.isEmpty { try context.save() }
        return selected.map { documents[$0] }.joined(separator: "\n\n")
    }
}
