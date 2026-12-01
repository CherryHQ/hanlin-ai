//
//  ModelRefreshService.swift
//  AI_HLY
//
//  Created by Claude on 2025/1/17.
//

import Foundation
import SwiftData
import HLModels
import SwiftUI

// MARK: - 模型结构定义
typealias APIModelResponse = DirectoryModel

struct ModelCapabilities {
    var supportsTextGen: Bool
    var supportsMultimodal: Bool
    var supportsReasoning: Bool
    var supportReasoningChange: Bool
    var supportsImageGen: Bool
    var supportsVoiceGen: Bool
    var supportsToolUse: Bool
}

enum ModelCapabilityProbeStep: String, CaseIterable, Identifiable {
    case textGen
    case vision
    case reasoning
    case reasoningControl
    case toolUse
    case imageGen
    case voiceGen

    var id: String { rawValue }

    var title: String {
        let currentLanguage = Locale.preferredLanguages.first ?? "zh-Hans"
        let isZh = currentLanguage.hasPrefix("zh")
        switch self {
        case .textGen:
            return isZh ? "文本生成" : "Text Generation"
        case .vision:
            return isZh ? "视觉理解" : "Vision"
        case .reasoning:
            return isZh ? "深度思考" : "Reasoning"
        case .reasoningControl:
            return isZh ? "思考模式可控" : "Reasoning Control"
        case .toolUse:
            return isZh ? "工具使用" : "Tool Use"
        case .imageGen:
            return isZh ? "图像生成" : "Image Generation"
        case .voiceGen:
            return isZh ? "语音生成" : "Voice Generation"
        }
    }
}

enum ModelCapabilityProbeStatus {
    case pending
    case running
    case success
    case failure
}

struct ModelCapabilityProbeSummary {
    let capabilities: ModelCapabilities
}

enum ModelCapabilityProbeError: LocalizedError {
    case invalidAPIKey
    case invalidURL
    case invalidResponse
    case httpError(statusCode: Int)

    var errorDescription: String? {
        let currentLanguage = Locale.preferredLanguages.first ?? "zh-Hans"
        let isZh = currentLanguage.hasPrefix("zh")
        switch self {
        case .invalidAPIKey:
            return isZh ? "无效的 API Key" : "Invalid API Key"
        case .invalidURL:
            return isZh ? "无效的请求地址" : "Invalid URL"
        case .invalidResponse:
            return isZh ? "响应解析失败" : "Failed to parse response"
        case .httpError(let statusCode):
            return isZh ? "HTTP 错误: \(statusCode)" : "HTTP Error: \(statusCode)"
        }
    }
}

enum ModelCapabilityProbeFailure: Error {
    case failed(step: ModelCapabilityProbeStep, message: String)
}

enum ModelCapabilityProbeResult {
    case success
    case failure(String)
}

// MARK: - 模型刷新服务
class ModelRefreshService {

    private static var isZhLanguage: Bool {
        let currentLanguage = Locale.preferredLanguages.first ?? "zh-Hans"
        return currentLanguage.hasPrefix("zh")
    }

    // MARK: 获取模型列表
    static func fetchModelsFromAPI(apiKey: APIKeys) async throws -> [APIModelResponse] {
        guard let company = apiKey.company?.uppercased() else { throw ModelFetchError.invalidCompany }
        if company == "PERPLEXITY" { throw ModelFetchError.sonarDirectoryUnavailable }
        if RetiredProvider.contains(company) { throw ModelFetchError.discontinued }
        guard let key = apiKey.key, !key.isEmpty else { throw ModelFetchError.invalidAPIKey }
        Task { await ModelCatalogUpdates.shared.refreshIfNeeded() }
        let format: ProviderModelDirectory.Format
        switch apiKey.apiType {
        case .openAI, .openAIResponse: format = .compatible
        case .anthropic: format = .anthropic
        case .gemini: format = .gemini
        }
        let endpoint = apiKey.requestURL.flatMap { $0.isEmpty ? nil : $0 } ?? getDefaultBaseURL(for: company)
        let directory = try ProviderModelDirectory(company: company, format: format, endpoint: endpoint)
        var models: [DirectoryModel] = []
        var ids = Set<String>()
        var seen = Set<URL>()
        var next: URL? = directory.url
        while let url = next {
            try Task.checkCancellation()
            guard seen.insert(url).inserted else { throw ProviderModelDirectory.Failure.repeatedPage }
            let request = try directory.request(page: url, key: key)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw ModelFetchError.invalidResponse }
            guard http.statusCode == 200 else { throw ModelFetchError.httpError(statusCode: http.statusCode) }
            let page = try directory.decode(data, page: url)
            models.append(contentsOf: page.models.filter { ids.insert($0.id).inserted })
            next = page.next
        }
        if let url = URL(string: endpoint) {
            ModelCatalogStore.shared.recordDirectory(models, company: company, endpoint: url, key: key)
        }
        return models
    }

    // MARK: 获取默认 Base URL
    private static func getDefaultBaseURL(for company: String) -> String {
        switch company {
        case "OPENAI":
            return "https://api.openai.com"
        case "DEEPSEEK":
            return "https://api.deepseek.com"
        case "SILICONCLOUD":
            return "https://api.siliconflow.cn"
        case "CHERRY_IN":
            return "https://api.cherrystudio.ai"
        case "N1N":
            return "https://api.n1n.ai"
        case "MINIMAX":
            return "https://api.minimax.cn"
        case "STEP":
            return "https://api.stepfun.com"
        case "QWEN":
            return "https://dashscope.aliyuncs.com"
        case "ZHIPUAI":
            return "https://open.bigmodel.cn"
        case "DOUBAO":
            return "https://ark.cn-beijing.volces.com"
        default:
            return ""
        }
    }

    // MARK: - 能力探测
    static func probeModelCapabilities(
        modelId: String,
        company: String,
        context: ModelContext,
        update: @escaping (ModelCapabilityProbeStep, ModelCapabilityProbeStatus, String?) -> Void
    ) async throws -> ModelCapabilityProbeSummary {
        let currentLanguage = Locale.preferredLanguages.first ?? "zh-Hans"
        let isZh = currentLanguage.hasPrefix("zh")
        
        let config = try fetchAPIConfig(company: company, context: context)
        let baseName = modelId
        guard let endpoint = URL(string: config.requestURL) else { throw ModelCapabilityProbeError.invalidURL }
        let probe = ChatCapabilityProbe(format: config.format.wireFormat(endpoint: endpoint), company: company,
                                        endpoint: endpoint, model: modelId, key: config.apiKey)
        var capabilities = ModelCapabilities(
            supportsTextGen: false,
            supportsMultimodal: false,
            supportsReasoning: false,
            supportReasoningChange: false,
            supportsImageGen: false,
            supportsVoiceGen: false,
            supportsToolUse: false
        )

        update(.textGen, .running, nil)
        let textResult = await runProbe(.text, using: probe)
        switch textResult {
        case .success:
            capabilities.supportsTextGen = true
            update(.textGen, .success, nil)
        case .failure(let message):
            update(.textGen, .failure, message)
        }

        update(.vision, .running, nil)
        if capabilities.supportsTextGen {
            let visionResult = await runProbe(.vision, using: probe)
            switch visionResult {
            case .success:
                capabilities.supportsMultimodal = true
                update(.vision, .success, nil)
            case .failure(let message):
                update(.vision, .failure, message)
            }
        } else {
            update(.vision, .failure, isZh ? "文本生成不可用，已跳过" : "Text generation unavailable, skipped")
        }

        update(.reasoning, .running, nil)
        if capabilities.supportsTextGen {
            let reasoningResult = await runProbe(.reasoningOn, using: probe)
            switch reasoningResult {
            case .success:
                capabilities.supportsReasoning = true
                update(.reasoning, .success, nil)
            case .failure(let message):
                update(.reasoning, .failure, message)
            }
        } else {
            update(.reasoning, .failure, isZh ? "文本生成不可用，已跳过" : "Text generation unavailable, skipped")
        }

        update(.reasoningControl, .running, nil)
        if ProviderProfile.requiresThinking(company: company, model: modelId) {
            update(.reasoningControl, .failure, isZh ? "该模型始终开启思考" : "This model always reasons.")
        } else if capabilities.supportsReasoning {
            let controlResult = await runProbe(.reasoningOff, using: probe)
            switch controlResult {
            case .success:
                capabilities.supportReasoningChange = true
                update(.reasoningControl, .success, nil)
            case .failure(let message):
                update(.reasoningControl, .failure, message)
            }
        } else {
            update(.reasoningControl, .failure, isZh ? "深度思考不可用，已跳过" : "Reasoning unavailable, skipped")
        }

        update(.toolUse, .running, nil)
        if capabilities.supportsTextGen {
            let toolResult = await runProbe(.tool, using: probe)
            switch toolResult {
            case .success:
                capabilities.supportsToolUse = true
                update(.toolUse, .success, nil)
            case .failure(let message):
                update(.toolUse, .failure, message)
            }
        } else {
            update(.toolUse, .failure, isZh ? "文本生成不可用，已跳过" : "Text generation unavailable, skipped")
        }

        update(.imageGen, .running, nil)
        let imageResult = await probeImageGen(baseName: baseName, company: company, requestURL: config.requestURL,
                                              apiKey: config.apiKey, textOutput: capabilities.supportsTextGen)
        switch imageResult {
        case .success:
            capabilities.supportsImageGen = true
            update(.imageGen, .success, nil)
        case .failure(let message):
            update(.imageGen, .failure, message)
        }

        update(.voiceGen, .running, nil)
        let voiceResult: ModelCapabilityProbeResult
        if SpeechGeneration.usesSpeechEndpoint(company: company, model: baseName) {
            do {
                _ = try await SpeechGenerationService.asset(endpoint: endpoint, key: config.apiKey, company: company,
                                                           model: baseName, displayName: baseName, text: "Hello.")
                voiceResult = .success
            } catch { voiceResult = .failure(error.localizedDescription) }
        } else {
            voiceResult = await runProbe(.audio, using: probe)
        }
        switch voiceResult {
        case .success:
            capabilities.supportsVoiceGen = true
            update(.voiceGen, .success, nil)
        case .failure(let message):
            update(.voiceGen, .failure, message)
        }

        return ModelCapabilityProbeSummary(capabilities: capabilities)
    }

    private static func fetchAPIConfig(company: String, context: ModelContext) throws -> (apiKey: String, requestURL: String, format: APIType) {
        let predicate = #Predicate<APIKeys> { $0.company == company }
        let fetchDescriptor = FetchDescriptor<APIKeys>(predicate: predicate)
        guard let key = try? context.fetch(fetchDescriptor).first else {
            throw ModelCapabilityProbeError.invalidAPIKey
        }
        guard let apiKey = key.key, !apiKey.isEmpty else {
            throw ModelCapabilityProbeError.invalidAPIKey
        }
        guard let requestURL = key.requestURL, !requestURL.isEmpty else {
            throw ModelCapabilityProbeError.invalidURL
        }
        return (apiKey, requestURL, key.apiType)
    }

    private static let visionProbePNG = "iVBORw0KGgoAAAANSUhEUgAAAMgAAABQCAIAAADTD63nAAAGDElEQVR4nO3dX0hTfRgH8N9x1lJaQoKJmhfWTYEEQpCUGKIgSjB1/dPMq7ypiRRCRci80CQ0zNKroEJdwiSCWkXRP7Qb/8D8ExIoXhgWOVpdJCw9rovnfX+M1/Q9tj3nNPf9XD1n5/zOnsl353fO2VQlEAgIgHCLMboB2JgQLGCBYAELBAtYIFjAAsECFggWsECwgAWCBSwQLGCBYAELBAtYIFjAAsECFggWsECwgAWCBSwQLGCBYAELBAtYIFjAwphgLS4uJiUlKf+6c+eOllHNzc1yyLdv39b7pBMTE3J4d3e3liHDw8NySF9fX/CqN2/eyFUDAwMae/j+/XtycjKN2rJly/T0tMaBFRUV8ulaW1s1jjKQMcFyu93z8/Nysaury5A29JeQkNDc3Ey13++vra3VMqq/v9/pdFK9Z8+empoapvbCyJhg3b17N3jx7du3Hz9+NKQT/VVVVWVnZ1P9+PFjt9u99vaqqtrtdrnY3t6+adMmxv7CxIBgeb3eJ0+eCCEURbFYLEKI5eVl+Y7c8BRFuXXrVkzMPz/52tpav9+/xvadnZ2jo6NUl5WV5efns7cYDgYEq6enZ3FxUQhx+PDho0eP0oPRMxsKIbKyss6cOUP11NRUS0vLalvOz8/X19dTHR8ff/36dT36CwcDgiXnwcrKyhMnTlA9MTEh35fRoLGxcfv27VQ3NTXNzs7+drOLFy/Ky5RLly6lp6fr017o9A7W2NiYx+MRQsTFxdlstry8vKSkJFql8UptY0hMTGxsbKR6YWHh/PnzK7cZHByU18sZGRl1dXX69RcyvYMlD1dWq9VisZhMJpvNRo84nc7l5WWd+zFQdXV1VlYW1X19fS9fvgxeGwgEzp07J/9kS1tbm9ls1rvFEOgarKWlpZ6eHqpPnz5NhZwN5+bmXr16pWc/xoqJieno6FAUhRbtdjudepLbt28PDQ1RXVRUdOTIEQNaDIGuwXr69OmXL1+EEMnJyQUFBfTgoUOH0tLSqI6q2VAIceDAAfkGm5ycbG9vp9rn812+fJlqs9l848YNY/oLga7BkvNgeXm5yWSiWlGUY8eOUf3gwYOFhQU9WzLctWvXEhISqG5oaPj06ZMQ4sqVK16vlx68cOHC7t27DevvjwX04vV6N2/eTE/q8XiCVw0ODsp+nE7nanu4evWq3Mzn8623gfHx8VB+UC6XK3hvr1+/lqv6+/vX20ywtrY2uatTp055PB75rtu5c+ePHz9C2blR9DtiOZ3Onz9/CiEyMzP37dsXvGr//v27du2iOtpmQyHE2bNnMzMzqe7u7rbZbKqq0mJra2t8fLxxrf05/YJ17949KuRZRbDjx49T8fz5czoPix6xsbE3b96Ui1NTU1Tk5eXJG8gRR6dgvX//fmRkRAhhMpkqKipWbnDy5EkqlpaWent7ufvp6urScjyX12XccnNz5dUx+U/aIo5OwZI3+lRVTUlJUVaQc4FY/2zocDhW7pA8fPgwjK+CVUtLy9atW+Wi3W7fu3evgf2ESI9gqaoqb19pMTQ09OHDB75+/k6pqanyA0QhhMPhMK6XMNAjWM+ePfv8+fO6hkThKbwQYtu2bb+tI5EewZK3rwoKCtY+pyksLKQt13WEczgcq+3QarWG+9WAJuzB8vl8jx49olqeoa9Gfm44MzPz7t073s6AE3uw7t+/T19kM5vNpaWla29stVpjY2OpjqpvaG087MGS82BRUZH87GI1iYmJubm5VLtcLrqhCpGIN1iTk5PyVlB5ebmWIWVlZVR8/fqVvsEMkYg3WPJwZbFYiouLtQwpLS2V3wePlNkwJydntRtpEXpTLXSMwVJVVd41KCkpiYuL0zJqx44dBw8epNrtdv/B7w/C34AxWC9evJibm6P6f68Hg8lrQ7/f73K5wt8Z8FMC+H+FwAB/uwFYIFjAAsECFggWsECwgAWCBSwQLGCBYAELBAtYIFjAAsECFggWsECwgAWCBSwQLGCBYAELBAtYIFjAAsECFggWsECwgAWCBSwQLGCBYAELBAtYIFjAAsECFggWsECwgAWCBSwQLGDxC6FJ0+pJctH8AAAAAElFTkSuQmCC"

    private static func runProbe(_ kind: ChatProbeKind, using probe: ChatCapabilityProbe) async -> ModelCapabilityProbeResult {
        let content: Any
        var tools: [[String: Any]] = []
        switch kind {
        case .audio: content = "Say hello."
        case .text: content = "Reply with OK."
        case .vision:
            let profile = ProviderProfile(company: probe.company, model: probe.model, format: probe.format)
            content = [["type": "image_url", "image_url": profile.imageURLValue(base64String: visionProbePNG, mimeType: "image/png")],
                       ["type": "text", "text": "Transcribe the text in this image."]]
        case .reasoningOn, .reasoningOff: content = "What is 17 times 23? Give the final number."
        case .tool:
            content = "Call get_current_time to find the current time."
            tools = [["type": "function", "function": ["name": "get_current_time",
                      "description": "Get the current time.", "parameters": ["type": "object", "properties": [:]]]]]
        }
        do {
            let confirmed = try await probe.run(kind, messages: [["role": "user", "content": content]], tools: tools)
            return confirmed ? .success : .failure(isZhLanguage ? "响应未证实此能力" : "The response did not confirm this capability.")
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    private static func probeImageGen(baseName: String, company: String, requestURL: String, apiKey: String, textOutput: Bool) async -> ModelCapabilityProbeResult {
        let prompt = isZhLanguage ? "生成一张测试图片" : "Generate a test image"
        do {
            guard let endpoint = URL(string: requestURL) else { throw URLError(.badURL) }
            let request = try ImageGenerationRequest.make(endpoint: endpoint, company: company, model: baseName,
                                                          key: apiKey, prompt: prompt, textOutput: textOutput)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            guard (200..<300).contains(http.statusCode) else { return .failure("HTTP \(http.statusCode)") }
            _ = try await GeneratedImageResult.image(from: data, company: company, key: apiKey, endpoint: endpoint)
            return .success
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    // MARK: 添加模型到数据库
    static func addModelToDatabase(
        modelId: String,
        displayName: String,
        company: String,
        context: ModelContext,
        capabilities: ModelCapabilities? = nil, directoryModel: DirectoryModel? = nil
    ) throws {
        // 检查是否已存在
        let targetName = modelId + "_repeat_" + company
        let fetchDescriptor = FetchDescriptor<AllModels>(
            predicate: #Predicate { model in
                model.name == targetName
            }
        )

        let existingModels = try context.fetch(fetchDescriptor)
        guard existingModels.isEmpty else {
            throw ModelFetchError.modelAlreadyExists
        }

        // 获取下一个位置
        let allModelsDescriptor = FetchDescriptor<AllModels>()
        let allModels = try context.fetch(allModelsDescriptor)
        let nextPosition = (allModels.map { $0.position ?? 999 }.max() ?? 0) + 1

        let metadata = ModelCatalogStore.shared.entry(company: company, model: modelId)
        let speechOnly = SpeechGeneration.usesSpeechEndpoint(company: company, model: modelId)
        let outputModalities = directoryModel?.outputs ?? metadata?.outputs
        let mandatoryThinking = ProviderProfile.requiresThinking(company: company, model: modelId)
        let kimi = KimiModelRules(company: company, model: modelId)
        let resolvedCapabilities = capabilities ?? ModelCapabilities(
            supportsTextGen: outputModalities?.contains("text") ?? !speechOnly,
            supportsMultimodal: directoryModel?.inputs?.contains("image") ?? metadata?.inputs.contains("image") ?? false,
            supportsReasoning: directoryModel?.reasoning ?? metadata?.reasoning ?? false,
            supportReasoningChange: directoryModel?.reasoningControl ?? metadata?.reasoningOptions ?? false,
            supportsImageGen: outputModalities?.contains("image") ?? false,
            supportsVoiceGen: outputModalities?.contains("audio") ?? speechOnly,
            supportsToolUse: directoryModel?.tools ?? metadata?.tools ?? false
        )

        // 创建新模型
        let newModel = AllModels(
            name: modelId + "_repeat_" + company,
            displayName: displayName,
            identity: "model",
            position: nextPosition,
            company: company,
            price: 2, // 默认适中价格
            isHidden: false,
            supportsSearch: false,
            supportsTextGen: resolvedCapabilities.supportsTextGen,
            supportsMultimodal: resolvedCapabilities.supportsMultimodal,
            supportsReasoning: mandatoryThinking || resolvedCapabilities.supportsReasoning,
            supportReasoningChange: !mandatoryThinking && (kimi?.allowsThinkingToggle ?? resolvedCapabilities.supportReasoningChange),
            supportsImageGen: resolvedCapabilities.supportsImageGen,
            supportsVoiceGen: resolvedCapabilities.supportsVoiceGen,
            supportsToolUse: resolvedCapabilities.supportsToolUse,
            systemProvision: false // 用户添加的模型
        )

        context.insert(newModel)
        try context.save()
    }

    // MARK: 从数据库删除模型
    static func removeModelFromDatabase(
        modelName: String,
        context: ModelContext
    ) throws {
        let targetName = modelName
        let fetchDescriptor = FetchDescriptor<AllModels>(
            predicate: #Predicate { model in
                model.name == targetName
            }
        )

        let models = try context.fetch(fetchDescriptor)
        for model in models {
            // 只能删除非系统预置的模型
            if !model.systemProvision {
                context.delete(model)
            }
        }

        try context.save()
    }
}

// MARK: - 错误定义
enum ModelFetchError: LocalizedError {
    case discontinued
    case sonarDirectoryUnavailable
    case invalidAPIKey
    case invalidCompany
    case invalidURL
    case invalidResponse
    case httpError(statusCode: Int)
    case decodingError
    case modelAlreadyExists
    case systemModelCannotBeDeleted

    var errorDescription: String? {
        let currentLanguage = Locale.preferredLanguages.first ?? "zh-Hans"
        let isZh = currentLanguage.hasPrefix("zh")
        switch self {
        case .sonarDirectoryUnavailable:
            return isZh ? "Sonar 聊天接口没有动态目录。要获取 Perplexity 的模型列表，请使用 Perplexity Orchestrator 供应商。" : "The Sonar chat endpoint has no dynamic directory. Select the Perplexity Orchestrator provider to list models."
        case .discontinued:
            return isZh ? "该供应商已停止 API 服务" : "This provider has discontinued its API service."
        case .invalidAPIKey:
            return isZh ? "无效的 API 密钥" : "Invalid API key"
        case .invalidCompany:
            return isZh ? "无效的厂商信息" : "Invalid provider"
        case .invalidURL:
            return isZh ? "无效的请求地址" : "Invalid request URL"
        case .invalidResponse:
            return isZh ? "无效的响应" : "Invalid response"
        case .httpError(let statusCode):
            return isZh ? "HTTP 错误: \(statusCode)" : "HTTP error: \(statusCode)"
        case .decodingError:
            return isZh ? "解析响应失败" : "Failed to decode response"
        case .modelAlreadyExists:
            return isZh ? "模型已存在" : "Model already exists"
        case .systemModelCannotBeDeleted:
            return isZh ? "系统预置模型无法删除" : "System model cannot be deleted"
        }
    }
}
