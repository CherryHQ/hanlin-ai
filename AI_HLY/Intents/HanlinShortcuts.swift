import AppIntents
import SwiftData
import SwiftUI

struct SkillEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "技能"
    static let defaultQuery = SkillQuery()
    let id: UUID
    let name: String
    let summary: String
    var displayRepresentation: DisplayRepresentation { .init(title: "\(summary)", subtitle: "\(name)") }
}

struct SkillQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [UUID]) async throws -> [SkillEntity] {
        let entities = try all()
        return identifiers.compactMap { id in entities.first { $0.id == id } }
    }
    @MainActor func suggestedEntities() async throws -> [SkillEntity] { try all() }
    @MainActor func entities(matching string: String) async throws -> [SkillEntity] {
        try all().filter { $0.name.localizedCaseInsensitiveContains(string) || $0.summary.localizedCaseInsensitiveContains(string) }
    }
    @MainActor private func all() throws -> [SkillEntity] {
        try HLSkillRecord.active(in: AppDataManager.storage.get().mainContext).map {
            SkillEntity(id: $0.id, name: $0.name, summary: $0.summary)
        }
    }
}

struct AskHanlinIntent: AppIntent {
    static let title: LocalizedStringResource = "问翰林"
    static let openAppWhenRun = false
    @Parameter(title: "问题") var prompt: String
    @Parameter(title: "技能") var skill: SkillEntity?
    @Parameter(title: "附件") var files: [IntentFile]?

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let answer: String
        if #available(iOS 27, *) {
            answer = try await performBackgroundTask {
                await MainActor.run { progress.localizedDescription = String(localized: "问翰林") }
                return try await runQuestion(timeout: nil, progress: progress)
            }
        } else {
            answer = try await runQuestion(timeout: .seconds(25), progress: nil)
        }
        return .result(value: answer, dialog: "\(answer)")
    }

    @MainActor private func runQuestion(timeout: Duration?, progress: Progress?) async throws -> String {
        try await ShortcutRun.answer(prompt: prompt, skillID: skill?.id, files: files ?? [],
            container: AppDataManager.storage.get(), timeout: timeout, progress: progress) { proposal in
                await confirmTool(proposal)
            }
    }

}

@available(iOS 27, *)
extension AskHanlinIntent: LongRunningIntent {}

struct RunSkillIntent: AppIntent {
    static let title: LocalizedStringResource = "运行技能"
    static let openAppWhenRun = false
    @Parameter(title: "技能") var skill: SkillEntity
    @Parameter(title: "任务说明") var prompt: String

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let answer = try await ShortcutRun.answer(prompt: prompt, skillID: skill.id, files: [],
            container: AppDataManager.storage.get()) { proposal in
                await confirmTool(proposal)
            }
        return .result(value: answer, dialog: "\(answer)")
    }
}

struct DailyBriefIntent: AppIntent {
    static let title: LocalizedStringResource = "翰林晨报"
    static let openAppWhenRun = false
    @Parameter(title: "关注事项") var focus: String?

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let date = Date.now.formatted(date: .complete, time: .omitted)
        let instructions = String(localized: "整理今天的晨报。根据可用的日程与提醒工具列出今日安排和待办；无法读取时说明原因，勿虚构。")
        let prompt = [date, instructions, focus].compactMap { $0 }.joined(separator: "\n")
        let answer = try await ShortcutRun.answer(prompt: prompt, skillID: nil, files: [],
            container: AppDataManager.storage.get()) { proposal in await confirmTool(proposal) }
        return .result(value: answer, dialog: "\(answer)")
    }
}

private extension AppIntent {
    @MainActor func confirmTool(_ proposal: ToolProposal) async -> Bool {
        let details: String
        switch proposal {
        case .browser: return false
        case .remote(let server, let endpoint, let tool, let arguments):
            details = [server, endpoint, tool, arguments].joined(separator: "\n\n")
        case .write(let tool, let arguments):
            details = tool.rawValue + "\n" + tool.preview(arguments: arguments)
        case .python(let code): details = "Python\n" + code
        case .skill(let path, let script):
            let args = (try? JSONEncoder().encode(script.arguments)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
            let files = script.files.keys.sorted().map { key in
                key + "\n" + (script.files[key].flatMap { String(data: $0, encoding: .utf8) } ?? String(localized: "二进制文件"))
            }
            details = ([path, args] + files).joined(separator: "\n\n")
        case .event(let draft):
            let dates = [draft.start, draft.end, draft.due].compactMap { $0?.ISO8601Format() }
            details = ([String(describing: draft.kind), draft.title] + dates +
                [draft.location, draft.notes].compactMap { $0 }).joined(separator: "\n")
                + (draft.minutes.map { "\n" + String(localized: "提醒分钟数") + " " + String($0) } ?? "")
                + (draft.priority.map { "\n" + String(localized: "优先级") + " " + String($0) } ?? "")
        }
        do {
            try await requestConfirmation(actionName: .continue, dialog: "\(details)")
            return !Task.isCancelled
        } catch { return false }
    }
}

struct ShortcutCatalog: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskHanlinIntent(), phrases: ["用\(.applicationName)问一下"], shortTitle: "问翰林", systemImageName: "sparkles")
        AppShortcut(intent: DailyBriefIntent(), phrases: ["\(.applicationName)晨报"], shortTitle: "翰林晨报", systemImageName: "sun.max")
        AppShortcut(intent: RunSkillIntent(), phrases: ["用\(.applicationName)运行技能"], shortTitle: "运行技能", systemImageName: "wand.and.stars")
    }
}
