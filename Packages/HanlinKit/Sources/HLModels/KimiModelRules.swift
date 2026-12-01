/// Model-specific restrictions published for the Kimi API. Unknown IDs keep directory-driven behavior.
public enum KimiModelRules {
    case k3, k26, k27

    public init?(company: String, model: String) {
        guard company.uppercased() == "KIMI" else { return nil }
        switch model {
        case "kimi-k3", "kimi-k3.1-pro", "kimi-k3.1-pro-highspeed": self = .k3
        case "kimi-k2.6": self = .k26
        case "kimi-k2.7-code", "kimi-k2.7-code-highspeed": self = .k27
        default: return nil
        }
    }

    public var allowsThinkingToggle: Bool { self == .k26 }

    /// These exact first-party IDs have fully retired. K2.6 and K2.7 remain available to older accounts.
    public static let retiredChinaIDs: Set<String> = [
        "kimi-k2.5", "moonshot-v1-8k", "moonshot-v1-32k", "moonshot-v1-128k", "moonshot-v1-auto",
        "moonshot-v1-8k-vision-preview", "moonshot-v1-32k-vision-preview", "moonshot-v1-128k-vision-preview",
        "kimi-k2-0905-preview", "kimi-k2-0711-preview", "kimi-k2-turbo-preview", "kimi-k2-thinking",
        "kimi-k2-thinking-turbo", "kimi-latest", "kimi-thinking-preview"
    ]
}
