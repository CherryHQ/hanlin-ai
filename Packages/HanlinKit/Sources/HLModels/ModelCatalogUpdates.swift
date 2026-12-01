import Foundation

/// Fetch metadata only; credentials and provider configuration stay with the app.
public actor ModelCatalogUpdates {
    public static let shared = ModelCatalogUpdates(source: URL(string: "https://raw.githubusercontent.com/CherryHQ/AI_Hanlin/main/Packages/HanlinKit/Sources/HLModels/Resources/catalog.json")!, store: .shared)
    private let source: URL
    private let store: ModelCatalogStore
    private let session: URLSession
    private var lastAttempt: ContinuousClock.Instant?

    init(source: URL, store: ModelCatalogStore, session: URLSession = .shared) {
        self.source = source
        self.store = store
        self.session = session
    }

    public func refreshIfNeeded() async {
        let now = ContinuousClock.now
        if let lastAttempt, now - lastAttempt < .seconds(3600) { return }
        lastAttempt = now
        do {
            var request = URLRequest(url: source)
            request.cachePolicy = .reloadRevalidatingCacheData
            request.timeoutInterval = 8
            let (bytes, response) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            let limit = ModelCatalogStore.maximumBytes
            guard (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength <= limit else { return }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit else { return }
                data.append(byte)
            }
            try Task.checkCancellation()
            try store.install(data)
        } catch {
            // An offline device continues using the last compatible snapshot.
            return
        }
    }
}
