//
//  ProviderProfile.swift
//  AI_HLY
//
//  AICore —— 数据驱动的「服务商差异描述」。
//  对标 Cherry Studio v2 `provider/providerConfig.ts` + `provider/factory.ts`：
//  把各家在请求构造上的差异（系统角色、图片编码、推理参数风格、音频）集中成数据/规则，
//  消除散落在 processRemoteModel 里的 `modelInfo.company == "X"` 分支。
//
//  厂商原生参数按其接口文档处理，未迁移服务保留既有行为。

import Foundation

public struct ProviderProfile {

    /// 大写后的公司标识（与 modelInfo.company?.uppercased() 一致）
    let company: String

    public let spec: ModelSpec?
    private let requiresThinking: Bool

    public static func requiresThinking(company: String, model: String) -> Bool {
        if StepModelRules(company: company, model: model) != nil { return true }
        if MiniMaxModelRules(company: company, model: model) == .flash { return true }
        if KimiModelRules(company: company, model: model)?.allowsThinkingToggle == false { return true }
        return company.uppercased() == "ZHIPUAI" && ["glm-5.3", "glm-5.3-flash"].contains(model.lowercased())
    }

    private let step: StepModelRules?
    private let miniMax: MiniMaxModelRules?
    private let kimi: KimiModelRules?
    public var allowsTemperature: Bool { miniMax == nil && kimi == nil && spec?.temperature != false }
    public var allowsTopP: Bool { miniMax == nil && kimi == nil }
    private let efforts: [String]?
    private var overrides: Compat? { spec?.compat }
    private let defaults: Compat?
    private let format: ModelWireFormat

    public init(company: String, model: String = "", format: ModelWireFormat = .chat, reported: DirectoryModel? = nil, catalog: ModelCatalogStore = .shared) {
        self.company = company.uppercased()
        self.format = format
        requiresThinking = Self.requiresThinking(company: company, model: model)
        step = StepModelRules(company: company, model: model)
        miniMax = MiniMaxModelRules(company: company, model: model)
        kimi = KimiModelRules(company: company, model: model)
        defaults = Compat.providerDefaults[self.company]
        spec = model.isEmpty ? nil : catalog.entry(company: company, model: model)
        efforts = reported?.reportedEfforts ?? spec?.efforts
    }

    public var systemRole: String {
        guard format == .chat else { return "system" }
        return (overrides?.systemRole ?? defaults?.systemRole ?? .system).rawValue
    }

    public var tokenLimitField: String {
        if miniMax != nil { return "max_completion_tokens" }
        return (overrides?.tokenLimit ?? defaults?.tokenLimit ?? .maxTokens).rawValue
    }

    public func configureChatOutput(_ body: inout [String: Any]) {
        if step != nil { body["reasoning_format"] = "deepseek-style" }
        if miniMax != nil { body["reasoning_split"] = true }
    }

    public func imageURLValue(base64String: String, mimeType: String = "image/jpeg") -> [String: Any] {
        let raw = format == .chat && (overrides?.imageEncoding ?? defaults?.imageEncoding) == .rawBase64
        var value = ["url": raw ? base64String : "data:" + mimeType + ";base64," + base64String]
        if format == .chat && (overrides?.highImageDetail ?? defaults?.highImageDetail ?? false) {
            value["detail"] = "high"
        }
        return value
    }

    // MARK: - 推理开关（supportReasoningChange）
    /// 来源：processRemoteModel 中 `if modelInfo.supportReasoningChange { ... }` 分支。
    /// 注意：最后一种情况会改写 finalFormattedMessages（追加 /think 或 /no_think），
    ///       因此用 inout 传回。
    public func applyReasoningToggle(to requestBody: inout [String: Any],
                                     ifThink: Bool, effort: Int = 0,
                                     finalFormattedMessages: inout [[String: Any]]) throws {
        if requiresThinking { return }
        if miniMax == .m3 {
            requestBody["thinking"] = ["type": ifThink ? "adaptive" : "disabled"]
            return
        }
        if let kimi {
            if kimi.allowsThinkingToggle { requestBody["thinking"] = ["type": ifThink ? "enabled" : "disabled"] }
            return
        }
        switch overrides?.thinkingFormat ?? defaults?.thinkingFormat ?? .chatTemplate {
        case .enableThinking:
            requestBody["enable_thinking"] = ifThink
        case .thinkingType:
            requestBody["thinking"] = ["type": ifThink ? "enabled" : "disabled"]
        case .anthropicChat:
            if ifThink {
                let limit = requestBody[tokenLimitField] as? Int ?? 4096
                guard limit > 1024 else { throw AnthropicMessages.InvalidMessage("Extended thinking requires more than 1024 output tokens") }
                let budget = effort == 3 ? 16384 : effort == 2 ? 8192 : 1024
                requestBody["thinking"] = ["type": "enabled", "budget_tokens": min(budget, limit - 1)]
                requestBody.removeValue(forKey: "temperature")
                requestBody.removeValue(forKey: "top_p")
            } else {
                requestBody["thinking"] = ["type": "disabled"]
            }
        case .openRouter:
            requestBody["reasoning"] = ifThink ? ["enabled": true] as [String: Any] : ["effort": "none"]
        case .chatTemplate:
            // 给最后一句话加上 /think 或 /no_think
            if var lastMessage = finalFormattedMessages.last,
               lastMessage["role"] as? String == "user",
               var content = lastMessage["content"] as? String,
               !content.contains("/think") && !content.contains("/no_think") {
                content += ifThink ? " /think" : " /no_think"
                lastMessage["content"] = content
                finalFormattedMessages[finalFormattedMessages.count - 1] = lastMessage
            }
            requestBody["messages"] = finalFormattedMessages
        }
    }

    // MARK: - 推理深度（supportsReasoning && ifThink && thinkingLength != 0）
    public func applyReasoningLength(to requestBody: inout [String: Any], thinkingLength: Int) {
        if let step {
            requestBody["reasoning_effort"] = step.effort(thinkingLength)
            return
        }
        if let miniMax {
            requestBody["reasoning_effort"] = miniMax.effort(thinkingLength)
            return
        }
        guard (1...3).contains(thinkingLength) else { return }
        let requested = ["low", "medium", "high"][thinkingLength - 1]
        if ["QWEN", "MODELSCOPE", "SILICONCLOUD"].contains(company) {
            let budget = [1024, 8192, 16384][thinkingLength - 1]
            let ceiling = requestBody[tokenLimitField] as? Int
            requestBody["thinking_budget"] = min(budget, ceiling ?? spec?.maxOutput ?? budget)
            return
        }
        if company == "DEEPSEEK" || kimi == .k3 {
            requestBody["reasoning_effort"] = ModelSpec.lowHighMaxEffort(thinkingLength, supported: efforts)
            return
        }
        guard let effort = ModelSpec.effort(requested, supported: efforts) else { return }
        switch company {
        case "OPENROUTER": requestBody["reasoning"] = ["effort": effort]
        case "POE" where efforts != nil: requestBody["reasoning_effort"] = effort
        case "OPENAI", "GOOGLE", "XAI": requestBody["reasoning_effort"] = effort
        case "DOUBAO" where thinkingLength < 3 || efforts?.contains(effort) == true:
            requestBody["reasoning_effort"] = effort
        default: break
        }
    }

    // MARK: - 音频生成（supportsVoiceGen && ifAudio）
    public func applyAudio(to requestBody: inout [String: Any]) {
        requestBody["modalities"] = ["text", "audio"]
        requestBody["audio"] = company == "QWEN"
            ? ["voice": "Cherry", "format": "wav"]
            : ["voice": "alloy", "format": "pcm16"]
    }
}
