import Foundation
import CryptoKit

/// Reads the cached snapshot once. Installing metadata and persisting its revision are one operation.
public final class ModelCatalogStore: @unchecked Sendable {
    public static let shared = ModelCatalogStore(
        bundled: .bundled, cache: URL.cachesDirectory.appending(component: "hanlin-model-catalog.json"))
    public static let maximumBytes = 2 * 1024 * 1024

    private let bundled: ModelCatalog?
    private let cache: URL
    private let lock = NSLock()
    private var remote: ModelCatalog?

    private struct AccountLimits {
        let endpoint: URL
        let keyHash: SHA256.Digest
        let rows: [String: DirectoryModel]
    }
    private var accounts: [String: AccountLimits] = [:]

    public init(bundled: ModelCatalog?, cache: URL) {
        self.bundled = bundled
        self.cache = cache
        if let size = try? cache.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.maximumBytes,
           let data = try? Data(contentsOf: cache, options: .mappedIfSafe), let saved = try? ModelCatalog.decode(data),
           (saved.revision ?? 0) >= (bundled?.revision ?? 0) {
            remote = saved
        }
    }

    /// Publish only after the last page, so an interrupted refresh keeps the previous directory.
    public func recordDirectory(_ rows: [DirectoryModel], company: String, endpoint: URL, key: String) {
        var records: [String: DirectoryModel] = [:]
        for row in rows where row.reportedMaxOutput != nil || row.reportedEfforts != nil { records[row.id] = row }
        let account = AccountLimits(endpoint: endpoint, keyHash: SHA256.hash(data: Data(key.utf8)), rows: records)
        lock.withLock { accounts[company.uppercased()] = account }
    }

    public func outputLimit(_ requested: Int, company: String, model: String, endpoint: URL, key: String) -> Int {
        guard requested > 0 else { return requested }
        if let limit = reported(company: company, model: model, endpoint: endpoint, key: key)?.reportedMaxOutput {
            return min(requested, limit)
        }
        return entry(company: company, model: model)?.outputLimit(requested) ?? requested
    }

    public func reported(company: String, model: String, endpoint: URL, key: String) -> DirectoryModel? {
        lock.withLock {
            guard let account = accounts[company.uppercased()], account.endpoint == endpoint, let row = account.rows[model],
                  account.keyHash == SHA256.hash(data: Data(key.utf8)) else { return nil }
            return row
        }
    }

    public func entry(company: String, model: String) -> ModelSpec? {
        lock.withLock { remote?.entry(company: company, model: model) ?? bundled?.entry(company: company, model: model) }
    }

    /// Each release is a full snapshot; omissions fall back to metadata shipped with this app.
    @discardableResult
    public func install(_ data: Data) throws -> Bool {
        guard data.count <= Self.maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }
        let candidate = try ModelCatalog.decode(data)
        return try lock.withLock {
            let latest = max(remote?.revision ?? 0, bundled?.revision ?? 0)
            guard let revision = candidate.revision, revision > latest else { return false }
            try data.write(to: cache, options: .atomic)
            remote = candidate
            return true
        }
    }
}
