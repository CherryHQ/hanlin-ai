//
//  Services/APIManager.swift
//  AI_HLY
//
//  Created by 哆啦好多梦 on 4/2/25.
//

import Foundation
import HLModels
import HLFoundation
import PhotosUI
import SwiftData

// MARK: - 数据结构定义
struct VisionStreamData {
    var content: String?    // 回复内容
    var reasoning: String?  // 推理/思考过程
}

@MainActor
class VisionAPIManager {
    
    private let context: ModelContext
    private let session: URLSession
    
    init(context: ModelContext, session: URLSession = .shared) {
        self.session = session
        self.context = context
    }
    
    private func parseRequestErrorMessage(from data: Data) -> String? {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = json["error"] as? [String: Any] {
                if let message = error["message"] as? String, !message.isEmpty {
                    return message
                }
                if let detail = error["detail"] as? String, !detail.isEmpty {
                    return detail
                }
            }
            if let message = json["message"] as? String, !message.isEmpty {
                return message
            }
            if let detail = json["detail"] as? String, !detail.isEmpty {
                return detail
            }
            if let errorDescription = json["error_description"] as? String, !errorDescription.isEmpty {
                return errorDescription
            }
            if let errors = json["errors"] as? [String], !errors.isEmpty {
                return errors.joined(separator: "\n")
            }
        }

        if let text = String(data: data, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }

        return nil
    }

    private func readErrorBody(from bytes: URLSession.AsyncBytes, limit: Int = 4096) async throws -> Data {
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count >= limit {
                break
            }
        }
        return data
    }
    
    // MARK: - 记忆检索
    private func retrieveMemory(keyword: String) -> String {
        (try? MemoryRetrieval.recall(keyword, in: context)) ?? ""
    }

    // MARK: - 系统消息生成
    private func getVisionSystemMessage(
        modelDisplayName: String,
        modelInfo: AllModels,
        query: String
    ) -> String {
        let currentLanguage = Locale.preferredLanguages.first ?? "zh-Hans"
        let isZh = currentLanguage.hasPrefix("zh")
        
        // 当前时间
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm"
        let now = dateFormatter.string(from: Date())
        
        let weekFormatter = DateFormatter()
        weekFormatter.locale = Locale(identifier: currentLanguage)
        weekFormatter.dateFormat = "EEEE"
        let weekDay = weekFormatter.string(from: Date())
        
        // 模块 1：身份设定
        let identitySection: String = {
            if modelInfo.identity == "model" {
                return isZh
                    ? "# 你是视觉助手【\(modelDisplayName)】，正在帮助用户分析图片内容。"
                    : "# You are a vision assistant [\(modelDisplayName)], helping users analyze image content."
            } else {
                let config = modelInfo.characterDesign?.trimmingCharacters(in: .whitespacesAndNewlines)
                let hasConfig = config != nil && !(config!.isEmpty)
                
                if isZh {
                    return hasConfig
                    ? """
                    # 你是视觉助手【\(modelDisplayName)】。
                    你被设定为：
                    \(config!)
                    请记住你的设定，在回复时保证始终遵循这个设定。
                    """
                    : """
                    # 你是视觉助手【\(modelDisplayName)】。
                    请在回复中保持身份一致性与角色风格。
                    """
                } else {
                    return hasConfig
                    ? """
                    # You are a vision assistant [\(modelDisplayName)].
                    You have been configured as:
                    \(config!)
                    Please remember your configuration and always adhere to it when replying.
                    """
                    : """
                    # You are a vision assistant [\(modelDisplayName)].
                    Please maintain consistency in your identity and tone when responding.
                    """
                }
            }
        }()
        
        // 模块 2：时间信息
        let timeSection = isZh
            ? "# 当前时间：\(now)（\(weekDay)）"
            : "# Current Time: \(now) (\(weekDay))"
        
        // 模块 3：用户信息
        var userInfoSection = ""
        if let info = try? context.fetch(FetchDescriptor<UserInfo>()).first {
            var items: [String] = []
            if let name = info.name, !name.isEmpty {
                items.append(isZh ? "- 用户昵称：\(name)" : "- User Nickname: \(name)")
            }
            if let intro = info.userInfo, !intro.isEmpty {
                items.append(isZh ? "- 用户自我介绍：\n\(intro)" : "- User Self-Introduction:\n\(intro)")
            }
            if let requirements = info.userRequirements, !requirements.isEmpty {
                items.append(isZh ? "- 用户对你的要求：\n\(requirements)" : "- User Requests:\n\(requirements)")
            }
            if !items.isEmpty {
                userInfoSection = isZh
                    ? "# 当前用户信息：\n" + items.joined(separator: "\n\n")
                    : "# Current User Information:\n" + items.joined(separator: "\n\n")
            }
        }
        
        // 模块 4：记忆信息
        var memorySection = ""
        if !query.isEmpty {
            let result = retrieveMemory(keyword: query).trimmingCharacters(in: .whitespacesAndNewlines)
            
            if !result.isEmpty {
                memorySection = isZh
                ? """
                # 记忆
                在回答用户问题时，请尽量忘记大部分不相关的信息。只有当用户提供的信息与当前问题或对话内容非常相关时，才记住这些信息并加以使用。
                信息：
                \(result)
                """
                : """
                # Memory
                When answering user questions, try to forget most of the unrelated information. Only remember and use the information provided by the user when it is highly relevant to the current question or conversation content.
                Information:
                \(result)
                """
            }
        }
        
        // 汇总所有模块
        let sections = [
            identitySection,
            timeSection,
            userInfoSection,
            memorySection
        ].filter { !$0.isEmpty }
        
        return sections.joined(separator: "\n\n")
    }
    
    // MARK: - 流式请求方法
    func sendPhotoStreamRequest(
        message: [(role: String, image: UIImage?, text: String?)],
        modelInfo: AllModels,
        query: String = ""  // 用于记忆检索的关键词
    ) async throws -> AsyncThrowingStream<VisionStreamData, Swift.Error> {
        try Task.checkCancellation()
        let currentLanguage = Locale.preferredLanguages.first ?? "zh-Hans"
        
        let company = modelInfo.company ?? "Unknown"
        let provider = try context.fetch(FetchDescriptor<APIKeys>(predicate: #Predicate { $0.company == company })).first
        guard let apiKey = provider?.key else {
            throw NSError(domain: "APIConfigError", code: -1, userInfo: [NSLocalizedDescriptionKey: "无效的 API Key"])
        }
        
        guard let requestURLString = provider?.requestURL,
              let requestURL = URL(string: requestURLString), !requestURLString.isEmpty else {
            throw NSError(domain: "URLConfigError", code: -1, userInfo: [NSLocalizedDescriptionKey: "无效的请求 URL"])
        }
        
        let format = (provider?.apiType ?? .openAI).wireFormat(endpoint: requestURL)
        var formattedMessages: [[String: Any]] = []
        
        // 生成系统消息（包含身份设定、用户信息、记忆）
        let profile = ProviderProfile.make(for: modelInfo, format: format)
        let systemRole = profile.systemRole

        let systemMessage = getVisionSystemMessage(
            modelDisplayName: modelInfo.displayName ?? "",
            modelInfo: modelInfo,
            query: query
        )
        
        if !systemMessage.isEmpty {
            formattedMessages.append([
                "role": systemRole,
                "content": systemMessage
            ])
        }
        
        // 视觉分析指引
        let userMessage: String
        if currentLanguage.hasPrefix("zh") {
            userMessage = "解析图片的视觉语义，识别核心需求（例如：场景识别/内容翻译/对象辨认/情感支持/问题解答）并选择置信度最高的一个视角，不要展示选择的过程和理由，直接给出最终的针对该需求的图片分析内容。"
        } else {
            userMessage = "Analyze the visual semantics of the image, identify core needs (e.g., scene recognition/content translation/object identification/emotional support/question answering), and select the perspective with the highest confidence. Do not show the selection process or reasoning; directly provide the final image analysis content addressing that need."
        }

        formattedMessages.append([
            "role": "user",
            "content": userMessage
        ])
        
        // 遍历用户和 AI 过往对话，保持上下文
        for msg in message {
            var messageData: [String: Any] = ["role": msg.role]
            var contentArray: [[String: Any]] = []
            
            // 处理文本
            if let text = msg.text {
                contentArray.append(["type": "text", "text": text])
            }
            
            // 处理图片
            if let image = msg.image {
                guard let imageData = image.jpegData(compressionQuality: 0.9) else {
                    throw NSError(domain: "FileError", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法解析图片数据"])
                }
                let base64String = imageData.base64EncodedString()
                
                let imageUrlValue = profile.imageURLValue(base64String: base64String)
                contentArray.append(["type": "image_url", "image_url": imageUrlValue])
            }
            
            // 如果 `contentArray` 为空，则跳过
            if !contentArray.isEmpty {
                messageData["content"] = contentArray
                formattedMessages.append(messageData)
            }
        }
        
        let request = try ModelTextStream.request(format: format, endpoint: requestURL, key: apiKey, company: company,
            model: restoreBaseModelName(from: modelInfo.name ?? ""), messages: formattedMessages, temperature: 0)

        // 判断是否需要处理 <think> 标签的模型
        let useThinkTag = (
            (modelInfo.company == "ZHIPUAI" || modelInfo.company == "HANLIN")
            && modelInfo.supportsReasoning
            && (modelInfo.name?.hasPrefix("glm-z1") ?? false)
        )
        
        
        let (result, response) = try await session.bytes(for: request)
        
        guard let response = response as? HTTPURLResponse else {
            throw NSError(domain: "NetworkError", code: -1, userInfo: [NSLocalizedDescriptionKey: "HTTP 响应无效"])
        }
        
        guard 200...299 ~= response.statusCode else {
            let data = try await readErrorBody(from: result)
            let message = parseRequestErrorMessage(from: data)
            let description = message == nil || message?.isEmpty == true
            ? "请求错误（HTTP \(response.statusCode)）"
            : "请求错误（HTTP \(response.statusCode)）：\(message ?? "")"
            throw NSError(domain: "NetworkError", code: response.statusCode, userInfo: [NSLocalizedDescriptionKey: description])
        }
        
        let supportsReasoning = modelInfo.supportsReasoning
        
        return AsyncThrowingStream<VisionStreamData, Swift.Error> { continuation in
            let producer = Task(priority: .userInitiated) {
                do {
                    var taggedReasoning = TaggedReasoningStream(enabled: useThinkTag)
                    var decoder = ModelWireStream(format: format)
                    for try await event in SSEEvents(result) {
                        try Task.checkCancellation()
                        if event.endsModelStream { break }
                        if let object = try event.modelPayload(format: format) {
                            guard let decoded = try decoder.consume(object) else { continue }
                            let delta = decoded.delta
                            var responseData = VisionStreamData()
                            
                            // 处理 reasoning_content 或 reasoning 字段（兼容多种模型）
                            if supportsReasoning {
                                if let reasoningContent = delta["reasoning_content"] as? String ?? delta["reasoning"] as? String {
                                    responseData.reasoning = reasoningContent
                                }
                            }
                            
                            let part = taggedReasoning.consume(delta["content"] as? String ?? "", finished: decoded.finish != nil)
                            if !part.reasoning.isEmpty {
                                responseData.reasoning = (responseData.reasoning ?? "") + part.reasoning
                            }
                            if !part.content.isEmpty { responseData.content = part.content }

                            // 只有有内容时才 yield
                            if responseData.content != nil || responseData.reasoning != nil {
                                continuation.yield(responseData)
                            }
                            
                            if let reason = decoded.finish, reason != "stop" {
                                throw NSError(domain: "Vision", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
                            }
                        }
                    }
                    try decoder.verifyCompletion()
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { @Sendable _ in
                producer.cancel()
                result.task.cancel()
            }
        }
    }
}
