import AppIntents
import Foundation
import SwiftData
import UIKit

@MainActor
enum ShortcutRun {
    static func answer(prompt: String, skillID: UUID?, files: [IntentFile], container: ModelContainer,
                       timeout: Duration? = .seconds(25), progress: Progress? = nil,
                       approve: @escaping @MainActor (ToolProposal) async -> Bool) async throws -> String {
        let context = ModelContext(container)
        guard let timeout else {
            return try await execute(prompt: prompt, skillID: skillID, files: files, context: context, progress: progress, approve: approve)
        }
        let task = Task {
            try await execute(prompt: prompt, skillID: skillID, files: files, context: context, progress: progress, approve: approve)
        }
        var expired = false
        let timer = Task {
            try await Task.sleep(for: timeout)
            expired = true
            task.cancel()
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler {
            do {
                let value = try await task.value
                try Task.checkCancellation()
                return value
            } catch {
                if expired { throw URLError(.timedOut) }
                throw error
            }
        } onCancel: { task.cancel() }
    }

    private static func execute(prompt: String, skillID: UUID?, files: [IntentFile], context: ModelContext, progress: Progress?,
                                approve: @escaping @MainActor (ToolProposal) async -> Bool) async throws -> String {
        try Task.checkCancellation()
        progress?.totalUnitCount = Int64(files.count) + 3
        progress?.completedUnitCount = 0
        let question = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { throw failure("请输入问题。") }
        let chosen = try context.fetch(FetchDescriptor<UserInfo>()).first?.optimizationTextModel ?? ""
        let models = try context.fetch(FetchDescriptor<AllModels>(sortBy: [SortDescriptor(\.position)]))
        guard let index = models.firstIndex(where: { $0.name == chosen && !$0.isHidden && $0.supportsTextGen }),
              let name = models[index].name else { throw failure("请先在设置中选择优化模型。") }
        let model = models[index]
        var card: PromptCard?
        if let skillID {
            guard let skill = try context.fetch(FetchDescriptor<HLSkillRecord>(predicate: #Predicate { $0.id == skillID && $0.enabled })).first else {
                throw failure("技能未启用或不存在。")
            }
            card = PromptCard(name: skill.summary, content: try skill.document.markdown())
        }

        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var images: [UIImage] = [], documents: [String] = []
        progress?.localizedAdditionalDescription = String(localized: "准备输入")
        for file in files {
            try Task.checkCancellation()
            let filename = (file.filename as NSString).lastPathComponent
            if file.type?.conforms(to: .image) == true {
                guard model.company != "LOCAL", let image = UIImage(data: file.data) else { throw CocoaError(.fileReadUnsupportedScheme) }
                images.append(image)
            } else {
                guard !filename.isEmpty, filename != ".", filename != "..",
                      ["csv","py","txt","md","json","log","html","pdf","docx","xlsx","pptx"].contains((filename as NSString).pathExtension.lowercased())
                else { throw CocoaError(.fileReadUnsupportedScheme) }
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appending(component: filename)
                try file.data.write(to: url, options: .completeFileProtection)
                documents.append(filename + "\n" + (try await extractContent(from: url)))
            }
            progress?.completedUnitCount += 1
        }
        let input = ([question] + documents).joined(separator: "\n\n")
        let record = ChatRecords(name: String(question.prefix(60)), type: "chat", useModel: index)
        let user = ChatMessages(role: "user", text: input, images: images, promptUse: card.map { [$0] }, modelName: name,
                                modelDisplayName: model.displayName, record: record)
        user.isSessionRoot = true
        let group = UUID()
        func assistant(parent: UUID) -> ChatMessages {
            let message = ChatMessages(role: "assistant", text: "", modelName: name, modelDisplayName: model.displayName, groupID: group, record: record)
            message.parentID = parent
            record.activeLeafID = message.id
            context.insert(message)
            return message
        }
        context.insert(record)
        context.insert(user)
        var reply = assistant(parent: user.id)
        let first = reply
        try context.save()
        progress?.completedUnitCount += 1
        progress?.localizedAdditionalDescription = String(localized: "等待模型响应")
        let manager = APIManager(context: context, temporaryWorkspace: false, memorySourceID: record.id, approveTool: approve)
        do {
            let message = RequestMessage(role: "user", text: input, images: images, prompt: card.map { [$0] },
                                         modelName: name, modelDisplayName: model.displayName ?? name)
            let stream = try await manager.sendStreamRequest(messages: [message], modelName: name, groupID: group,
                ifSearch: false, ifKnowledge: false, ifToolUse: model.supportsToolUse, ifThink: false, ifAudio: false,
                ifPlanning: false, thinkingLength: 0, isObservation: false, temperature: -1, topP: -1, maxTokens: -1,
                canvasData: CanvasData(), selectedURLs: nil, selectedPromptsContent: nil, systemMessage: "Default",
                selectedImageSize: "square", imageReversePrompt: "")
            var started = false
            var characterCount = 0
            var lastProgress = Date.distantPast
            for try await delta in stream {
                try Task.checkCancellation()
                if let error = delta.errorInfo { throw NSError(domain: "HanlinShortcut", code: 2, userInfo: [NSLocalizedDescriptionKey: error]) }
                if let state = delta.operationalState, !state.isEmpty { progress?.localizedAdditionalDescription = state }
                if let text = delta.content {
                    reply.text = (reply.text ?? "") + text
                    characterCount += text.count
                    if !started, !text.isEmpty { progress?.completedUnitCount += 1; started = true }
                    if let progress, Date.now.timeIntervalSince(lastProgress) >= 1 {
                        progress.localizedAdditionalDescription = String(localized: "已收到 \(characterCount) 个字符")
                        lastProgress = .now
                    }
                }
                if let text = delta.reasoning { reply.reasoning = (reply.reasoning ?? "") + text }
                if let content = delta.toolContent { reply.toolContent = content; reply.toolName = delta.toolName }
                if let usage = delta.usage { first.modelUsageByRound[usage.round] = usage.counters }
                if let resources = delta.resources { reply.resources = resources }
                if let locations = delta.locations_info { reply.locationsInfo = locations }
                if let routes = delta.route_info { reply.routeInfos = routes }
                if let events = delta.events { reply.events = events }
                if let html = delta.htmlContent { reply.htmlContent = html }
                if let code = delta.code_info { reply.codeBlockData = code }
                if let knowledge = delta.knowledge_card { reply.knowledgeCard = knowledge }
                if let canvas = delta.canvas_info {
                    _ = try CanvasServices.saveCanvas(canvas, to: reply, in: context)
                    reply.showCanvas = true
                }
                if let replay = delta.modelReplay {
                    try? LocalModelReplay.store.save(replay, message: reply.id, text: reply.text ?? "", toolText: reply.toolContent)
                }
                if delta.splitMarkers != nil {
                    reply = assistant(parent: reply.id)
                    try context.save()
                }
            }
            try Task.checkCancellation()
            let output = reply.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !output.isEmpty else { throw URLError(.zeroByteResource) }
            record.infoDescription = String(output.prefix(80))
            record.lastEdited = Date()
            try context.save()
            if let progress { progress.completedUnitCount = progress.totalUnitCount }
            return output
        } catch {
            manager.cancelCurrentRequest()
            let status = ChatMessages(role: "error", text: error.localizedDescription, modelDisplayName: "System", record: record)
            status.parentID = reply.id
            record.activeLeafID = status.id
            context.insert(status)
            try? context.save()
            throw error
        }
    }

    private static func failure(_ key: String.LocalizationValue) -> NSError {
        NSError(domain: "HanlinShortcut", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: key)])
    }
}
