import Testing
import HLAgent

@Test func recallCombinesBM25SynonymsAndDeviceVectorScores() {
    let search = MemorySearch(stopWords: ["the"], synonyms: ["bike": ["bicycle"]])
    let documents = ["bike bike", "bicycle", "cycling commute", "office"]
    #expect(search.rank(query: "the bike", documents: documents) { _ in nil } == [0, 1])
    let scores = [0.72, 0.5, 0.85, 0.1]
    let ranked = search.rank(query: "bike", documents: documents) { scores[$0] }
    #expect(ranked.first == 0 && ranked.contains(2) && !ranked.contains(3))
    #expect(search.rank(query: "the", documents: documents) { _ in 1 }.isEmpty)
}

@Test func recallHandlesChineseWithoutWhitespaceAndBreaksTiesByInputOrder() {
    let search = MemorySearch(stopWords: [], synonyms: [:])
    #expect(search.rank(query: "咖啡", documents: ["喜欢喝咖啡", "喜欢喝咖啡", "今晚踢足球"]) { _ in nil } == [0, 1])
}
