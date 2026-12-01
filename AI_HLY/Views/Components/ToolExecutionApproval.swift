import SwiftUI
import HLTools
import HLRuntime

enum ToolProposal {
    case browser(RenderedWebPage)
    case skill(path: String, script: SkillScript)
    case remote(server: String, endpoint: String, tool: String, arguments: String)
    case write(RunWriteTool, String)
    case python(String)
    case event(CalendarWriteDraft)

    var supportsBackgroundApproval: Bool {
        if case .browser = self { return false }
        return true
    }

    var notificationTitle: String {
        switch self {
        case .browser: String(localized: "需要查看网页")
        case .skill(let path, _): String(localized: "请求运行技能脚本：\(path)")
        case .remote(let server, _, let tool, _): String(localized: "请求调用 \(server) / \(tool)")
        case .write(let tool, _):
            switch tool {
            case .saveMemory: String(localized: "请求保存记忆")
            case .updateMemory: String(localized: "请求更新记忆")
            case .createKnowledge: String(localized: "请求创建知识文档")
            case .createWebView: String(localized: "请求创建网页")
            case .createCanvas: String(localized: "请求创建画布")
            case .editCanvas: String(localized: "请求修改画布")
            }
        case .python: String(localized: "请求在本机运行 Python")
        case .event(let draft): String(localized: "请求写入日程：\(draft.title)")
        }
    }

    var notificationSummary: String {
        switch self {
        case .browser(let page): page.initialURL.absoluteString
        case .skill(_, let script): script.source
        case .remote(_, let endpoint, _, let arguments): "\(endpoint)\n\(arguments)"
        case .write(let tool, let arguments): tool.preview(arguments: arguments)
        case .python(let code): code
        case .event(let draft): draft.notes ?? draft.title
        }
    }
}

typealias ToolExecutionApproval = ToolApprovalGate<ToolProposal>

extension RunWriteTool {
    var approvalTitle: LocalizedStringKey {
        switch self {
        case .saveMemory: "保存记忆"
        case .updateMemory: "更新记忆"
        case .createKnowledge: "创建知识文档"
        case .createWebView: "创建网页"
        case .createCanvas: "创建画布"
        case .editCanvas: "修改画布"
        }
    }

    func preview(arguments: String) -> String {
        guard let fields = try? JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
        else { return arguments }
        return String(decoding: data, as: UTF8.self)
    }
}

struct RunToolApprovalSheet: View {
    let title: LocalizedStringKey
    let content: String
    var confirmation: LocalizedStringKey = "允许本次任务"
    let decide: (Bool) -> Void
    var body: some View {
        NavigationStack {
            ScrollView {
                Text(verbatim: content)
                    .font(.body.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { decide(false) } }
                ToolbarItem(placement: .confirmationAction) { Button(confirmation) { decide(true) } }
            }
        }
    }
}

struct CalendarApprovalSheet: View {
    let draft: CalendarWriteDraft
    let decide: (Bool) -> Void

    var body: some View {
        NavigationStack {
            Form {
                LabeledContent("标题", value: draft.title)
                if let date = draft.start { time("开始时间", date) }
                if let date = draft.end { time("结束时间", date) }
                if let date = draft.due { time("截止时间", date) }
                if let location = draft.location { LabeledContent("地点", value: location) }
                if let priority = draft.priority, priority > 0 { LabeledContent("优先级", value: String(priority)) }
                if let minutes = draft.minutes, minutes > 0 {
                    if draft.due == nil { Text("写入后 \(minutes) 分钟提醒") }
                    else { Text("截止前 \(minutes) 分钟提醒") }
                }
                if let notes = draft.notes {
                    Section("备注") { Text(verbatim: notes).textSelection(.enabled) }
                }
            }
            .navigationTitle(draft.kind == .calendar ? Text("添加日历事件") : Text("添加提醒事项"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { decide(false) } }
                ToolbarItem(placement: .confirmationAction) { Button("确认添加") { decide(true) } }
            }
        }
    }

    private func time(_ label: LocalizedStringKey, _ date: Date) -> some View {
        LabeledContent(label, value: date.formatted(.dateTime.year().month().day().hour().minute().second().timeZone()))
    }
}

struct SkillScriptApprovalSheet: View {
    let path: String
    let script: SkillScript
    let decide: (Bool) -> Void

    var body: some View {
        NavigationStack {
            List {
                Text(verbatim: path)
                Section("参数") {
                    let data = try? JSONEncoder().encode(script.arguments)
                    Text(verbatim: data.map { String(decoding: $0, as: UTF8.self) } ?? "[]").textSelection(.enabled)
                }
                Section("程序源码") { Text(verbatim: script.source).font(.body.monospaced()).textSelection(.enabled) }
                Section("包内文件") {
                    ForEach(script.files.keys.sorted().filter { $0 != script.path }, id: \.self) { name in
                        if let data = script.files[name], let text = String(data: data, encoding: .utf8) {
                            DisclosureGroup(name) { Text(verbatim: text).font(.caption.monospaced()).textSelection(.enabled) }
                        } else { Text(verbatim: name) }
                    }
                }
            }
            .navigationTitle("运行技能脚本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { decide(false) } }
                ToolbarItem(placement: .confirmationAction) { Button("允许此次调用") { decide(true) } }
            }
        }
    }
}
