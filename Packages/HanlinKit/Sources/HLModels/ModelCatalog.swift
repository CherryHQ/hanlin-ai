import Foundation

public struct ModelCatalog: Decodable, Sendable {
    public let revision: Int?
    public let minClientVersion: Int
    private let providers: [String: [String: ModelSpec]]
    public static let bundled: ModelCatalog? = {
        guard let url = Bundle.module.url(forResource: "catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? decode(data)
    }()

    public static func decode(_ data: Data) throws -> Self {
        let catalog = try JSONDecoder().decode(Self.self, from: data)
        guard catalog.minClientVersion == 1, catalog.providers.values.contains(where: { !$0.isEmpty }) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return catalog
    }

    public func entry(company: String, model: String) -> ModelSpec? {
        providers[company.uppercased()]?[model]
    }
}
