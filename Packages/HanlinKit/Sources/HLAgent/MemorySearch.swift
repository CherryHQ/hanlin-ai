import Foundation
import NaturalLanguage

public struct MemorySearch {
    private let stopWords: Set<String>
    private let synonyms: [String: Set<String>]

    public init(stopWords: Set<String>, synonyms: [String: [String]]) {
        self.stopWords = stopWords
        var expanded: [String: Set<String>] = [:]
        for (word, related) in synonyms {
            let group = Set(([word] + related).map { $0.lowercased() })
            for token in group { expanded[token, default: []].formUnion(group) }
        }
        self.synonyms = expanded
    }

    private func tokens(_ text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex).compactMap {
            let word = text[$0].lowercased()
            return stopWords.contains(word) ? nil : word
        }
    }

    /// Documents arrive newest first. Preserve that order when scores tie.
    public func rank(query: String, documents: [String], semanticScore: (Int) -> Double?) -> [Int] {
        let terms = Set(tokens(query))
        guard !terms.isEmpty, !documents.isEmpty else { return [] }
        let expanded = terms.reduce(into: terms) { $0.formUnion(synonyms[$1] ?? []) }
        var frequencies: [[String: Int]] = []
        var lengths: [Int] = []
        var documentFrequency: [String: Int] = [:]
        for text in documents {
            let words = tokens(text)
            lengths.append(words.count)
            var counts: [String: Int] = [:]
            for word in words where expanded.contains(word) { counts[word, default: 0] += 1 }
            for word in counts.keys { documentFrequency[word, default: 0] += 1 }
            frequencies.append(counts)
        }
        let n = Double(documents.count)
        let average = max(1, Double(lengths.reduce(0, +)) / n)
        var matches: [(index: Int, score: Double)] = []
        for index in documents.indices {
            var lexical = 0.0
            let normalization = 1.2 * (0.25 + 0.75 * Double(lengths[index]) / average)
            for word in frequencies[index].keys.sorted() {
                let df = Double(documentFrequency[word]!)
                let tf = Double(frequencies[index][word]!)
                let idf = log(1 + (n - df + 0.5) / (df + 0.5))
                lexical += (terms.contains(word) ? 1 : 0.65) * idf * tf * 2.2 / (tf + normalization)
            }
            let semantic = semanticScore(index) ?? 0
            guard lexical > 0 || semantic >= 0.65 else { continue }
            matches.append((index, lexical / (1 + lexical) + max(0, semantic)))
        }
        return matches.sorted { $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score }.map(\.index)
    }
}
