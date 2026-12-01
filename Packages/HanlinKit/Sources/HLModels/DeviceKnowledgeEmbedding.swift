import Foundation
import NaturalLanguage

@available(macOS 14, iOS 17, *)
public enum DeviceKnowledgeEmbedding {
    public struct Model: Sendable {
        public let identifier: String
        public let revision: Int
        public let scripts: [String]
        public let dimension: Int
    }

    public static let models: [Model] = {
        let preferred = Locale.preferredLanguages.first.flatMap { Locale(identifier: $0).language.languageCode?.identifier }
        var seen = Set<String>()
        return ([preferred ?? "en", "zh-Hans", "en", "ru", "ar", "hi", "th"]).compactMap { code in
            let language = NLLanguage(rawValue: code == "zh" ? "zh-Hans" : code)
            guard let model = NLContextualEmbedding(language: language), seen.insert(model.modelIdentifier).inserted else { return nil }
            return Model(identifier: model.modelIdentifier, revision: model.revision, scripts: model.scripts.map(\.rawValue), dimension: model.dimension)
        }
    }()

    public static func prepare(model identifier: String) async throws {
        guard let model = NLContextualEmbedding(modelIdentifier: identifier) else { throw CocoaError(.featureUnsupported) }
        if !model.hasAvailableAssets {
            guard try await model.requestAssets() == .available else { throw CocoaError(.fileReadNoSuchFile) }
        }
        try Task.checkCancellation()
    }

    public static func vectors(_ texts: [String], model identifier: String) async throws -> [[Float]] {
        try await prepare(model: identifier)
        guard let model = NLContextualEmbedding(modelIdentifier: identifier) else { throw CocoaError(.featureUnsupported) }
        try model.load()
        defer { model.unload() }
        return try texts.map { text in
            var sum = [Double](repeating: 0, count: model.dimension)
            var tokens = 0
            var start = text.startIndex
            while start < text.endIndex {
                try Task.checkCancellation()
                let end = text.index(start, offsetBy: 256, limitedBy: text.endIndex) ?? text.endIndex
                let part = String(text[start..<end])
                let result = try model.embeddingResult(for: part, language: nil)
                var last = part.startIndex
                result.enumerateTokenVectors(in: part.startIndex..<part.endIndex) { values, range in
                    for i in sum.indices { sum[i] += values[i] }
                    tokens += 1
                    last = range.upperBound
                    return true
                }
                if last > part.startIndex, result.sequenceLength >= model.maximumSequenceLength, last < part.endIndex {
                    start = text.index(start, offsetBy: part.distance(from: part.startIndex, to: last))
                } else { start = end }
            }
            guard tokens > 0 else { throw CocoaError(.fileReadCorruptFile) }
            return sum.map { Float($0 / Double(tokens)) }
        }
    }
}
