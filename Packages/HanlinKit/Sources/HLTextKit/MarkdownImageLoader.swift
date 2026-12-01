#if canImport(UIKit)
import UIKit
import ImageIO

actor MarkdownImageLoader {
    static let shared = MarkdownImageLoader()
    private let cache = NSCache<NSURL, UIImage>()
    private let session: URLSession
    private let maxBytes = 16 * 1024 * 1024

    private init() {
        cache.totalCostLimit = 32 * 1024 * 1024
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        session = URLSession(configuration: config)
    }

    func image(at url: URL) async -> UIImage? {
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        let source: CGImageSource?
        switch url.scheme?.lowercased() {
        case "https", "http":
            guard url.user == nil, url.password == nil,
                  let (file, response) = try? await session.download(from: url) else { return nil }
            defer { try? FileManager.default.removeItem(at: file) }
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxBytes,
                  let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
            source = CGImageSourceCreateWithData(data as CFData, nil)
        case "data":
            let spec = url.absoluteString
            guard let comma = spec.firstIndex(of: ","), spec[..<comma].lowercased().hasPrefix("data:image/"),
                  spec[..<comma].lowercased().hasSuffix(";base64"), spec.utf8.count <= maxBytes * 4 / 3 + 128,
                  let data = Data(base64Encoded: String(spec[spec.index(after: comma)...])) else { return nil }
            source = CGImageSourceCreateWithData(data as CFData, nil)
        default: return nil
        }
        guard !Task.isCancelled, let source else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceShouldCacheImmediately: true,
                                         kCGImageSourceThumbnailMaxPixelSize: 2048]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cg)
        cache.setObject(image, forKey: url as NSURL, cost: cg.bytesPerRow * cg.height)
        return image
    }
}
#endif
