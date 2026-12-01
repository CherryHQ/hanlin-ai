import Foundation
#if canImport(Translation)
import Translation
#endif

/// Availability and language mapping helper for Apple's offline Translation framework (iOS 18+).
public enum OfflineTranslationService {
    public enum PairStatus: Equatable, Sendable {
        case installed
        case supported
        case unsupported
    }

    /// Maps common app language labels or BCP-47 tags into canonical `Locale.Language` identifiers.
    public static func normalizedIdentifier(for input: String) -> String {
        let lower = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "zh", "zh-cn", "zh-hans", "中文", "简体中文", "chinese":
            return "zh-Hans"
        case "zh-tw", "zh-hk", "zh-hant", "繁体中文":
            return "zh-Hant"
        case "en", "en-us", "en-gb", "英文", "英语", "english":
            return "en"
        case "ja", "ja-jp", "日文", "日语", "japanese":
            return "ja"
        case "ko", "ko-kr", "韩文", "韩语", "korean":
            return "ko"
        case "fr", "法语", "french":
            return "fr"
        case "de", "德语", "german":
            return "de"
        case "es", "西班牙语", "spanish":
            return "es"
        default:
            return input.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    public static func status(from source: String, to target: String) async -> PairStatus {
        #if canImport(Translation)
        if #available(iOS 18.0, macOS 15.0, *) {
            let sourceLang = Locale.Language(identifier: normalizedIdentifier(for: source))
            let targetLang = Locale.Language(identifier: normalizedIdentifier(for: target))
            let availability = LanguageAvailability()
            let state = await availability.status(from: sourceLang, to: targetLang)
            switch state {
            case .installed: return .installed
            case .supported: return .supported
            case .unsupported: return .unsupported
            @unknown default: return .unsupported
            }
        }
        #endif
        return .unsupported
    }
}
