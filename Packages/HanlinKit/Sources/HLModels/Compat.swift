/// Optional per-model overrides for the OpenAI-compatible chat protocol.
public struct Compat: Codable, Sendable {
    public enum SystemRole: String, Codable, Sendable { case system, developer }
    public enum ImageEncoding: String, Codable, Sendable { case dataURL, rawBase64 }
    public enum ThinkingFormat: String, Codable, Sendable {
        case enableThinking, thinkingType, anthropicChat, openRouter, chatTemplate
    }
    public enum TokenLimit: String, Codable, Sendable {
        case maxTokens = "max_tokens"
        case maxCompletionTokens = "max_completion_tokens"
    }

    public var systemRole: SystemRole?
    public var imageEncoding: ImageEncoding?
    public var highImageDetail: Bool?
    public var thinkingFormat: ThinkingFormat?
    public var tokenLimit: TokenLimit?

    static let providerDefaults: [String: Compat] = [
        "OPENAI": Compat(systemRole: .developer, tokenLimit: .maxCompletionTokens),
        "ZHIPUAI": Compat(imageEncoding: .rawBase64, thinkingFormat: .thinkingType),
        "HANLIN": Compat(imageEncoding: .rawBase64, thinkingFormat: .thinkingType),
        "XAI": Compat(highImageDetail: true),
        "QWEN": Compat(thinkingFormat: .enableThinking),
        "MODELSCOPE": Compat(thinkingFormat: .enableThinking),
        "SILICONCLOUD": Compat(thinkingFormat: .enableThinking),
        "WENXIN": Compat(thinkingFormat: .enableThinking),
        "DEEPSEEK": Compat(thinkingFormat: .thinkingType),
        "DOUBAO": Compat(thinkingFormat: .thinkingType),
        "MIMO": Compat(thinkingFormat: .thinkingType, tokenLimit: .maxCompletionTokens),
        "ANTHROPIC": Compat(thinkingFormat: .anthropicChat),
        "OPENROUTER": Compat(thinkingFormat: .openRouter)
    ]
}
