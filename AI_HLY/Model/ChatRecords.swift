//
//  ChatRecords.swift
//  AI_HLY
//
//  Created by 哆啦好多梦 on 9/2/25.
//
//

import Foundation
import HLRuntime
import SwiftData
import SwiftUI

struct CanvasData: Codable, Hashable {
    var title: String = ""       // 画布标题
    var content: String = ""     // 画布文字
    var type: String = ""        // 画布类型
    var saved: Bool = false      // 是否已经保存
    var id: UUID? = nil          // 画布知识编号
    // Keep nested workspace references opaque to SwiftData's composite-attribute mapper.
    private(set) var sqlInputData: Data? = nil
    private(set) var lastExecutionData: Data? = nil
    var sqlInput: RunWorkspace.Input? {
        get { sqlInputData.flatMap { try? JSONDecoder().decode(RunWorkspace.Input.self, from: $0) } }
        set { sqlInputData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }
    var lastExecution: RunWorkspace.Receipt? {
        get { lastExecutionData.flatMap { try? JSONDecoder().decode(RunWorkspace.Receipt.self, from: $0) } }
        set { lastExecutionData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }
    var history: [String]? = []
    var index: Int? = 0
}

@Model
class ChatRecords {
    var activeLeafID: UUID?
    var id: UUID? = UUID()
    @Attribute(.spotlight)
    var name: String?
    var type: String?
    var infoDescription: String?
    var lastEdited: Date = Date()
    var isPinned: Bool = false
    var icon: String?                 // 存储图标名称
    var color: String?                // 颜色的名称
    var queuedDraftData: Data?
    var input: String? = ""           // 正在输入
    var useModel: Int? = -1           // 正在使用的模型
    var temperature: Double = -999    // 采样温度参数（默认 不设置）
    var topP: Double = -999           // 累积概率参数（默认 不设置）
    var maxTokens: Int = -999         // 最大输出参数，默认为 不设置
    var maxMessagesNum: Int = 20      // 消息数量参数，默认为 20
    var systemMessage: String? = ""   // 系统消息
    var useSystemMessage: Bool = true
    var canvas: CanvasData? = nil     // 画布信息
    @Relationship(deleteRule: .cascade)
    var messages: [ChatMessages]?
    
    // 初始化方法
    public init(
        id: UUID? = UUID(),
        name: String?,
        type: String?,
        description: String? = nil,
        lastEdited: Date = Date(),
        isPinned: Bool = false,
        icon: String = "bubble.left.circle",
        color: String = "hlBlue",
        input: String? = "",            // 正在输入
        useModel: Int? = -1,            // 正在使用的模型
        temperature: Double = -999,     // 采样温度参数（默认 不设置）
        topP: Double = -999,            // 累积概率参数（默认 不设置）
        maxTokens: Int = -999,          // 最大输出参数，默认为 不设置
        maxMessagesNum: Int = 20,       // 消息数量参数，默认为 20
        systemMessage: String? = "",
        useSystemMessage: Bool = true,
        canvas: CanvasData? = nil,
        messages: [ChatMessages]? = nil,
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.infoDescription = description
        self.lastEdited = lastEdited
        self.isPinned = isPinned
        self.icon = icon
        self.color = color
        self.input = input
        self.useModel = useModel
        self.temperature = temperature
        self.topP = topP
        self.maxTokens = maxTokens
        self.maxMessagesNum = maxMessagesNum
        self.systemMessage = systemMessage
        self.useSystemMessage = useSystemMessage
        self.canvas = canvas
        self.messages = messages
    }
}

extension ChatRecords {
    /// Old stores kept only one canvas. Give that surviving version one owner.
    func adoptLegacyCanvas(on path: [ChatMessages], branched: Bool) {
        guard let canvas, let leaf = path.last else { return }
        let owner = branched ? leaf : path.last(where: { $0.showCanvas == true }) ?? leaf
        guard owner.canvasVersion == nil else { return }
        owner.canvasVersion = canvas
        self.canvas = nil
    }
}

extension Array where Element == ChatMessages {
    var latestCanvasOwner: ChatMessages? { last { $0.canvasVersion != nil } }
}

extension ChatRecords {
    private struct QueuedDraft: Codable {
        let device: String
        let process: UUID
        let texts: [String]
    }

    private static let launchID = UUID()
    @MainActor private static let draftDeviceID: String = {
        let defaults = UserDefaults.standard
        let key = "queuedDraftDeviceID"
        if let saved = defaults.string(forKey: key) { return saved }
        let id = UUID().uuidString
        defaults.set(id, forKey: key)
        return id
    }()

    @MainActor func checkpointInputs(_ texts: [String], owner: UUID) throws {
        var drafts = try queuedDraftData.map { try PropertyListDecoder().decode([String: QueuedDraft].self, from: $0) } ?? [:]
        drafts[owner.uuidString] = texts.isEmpty ? nil : QueuedDraft(device: Self.draftDeviceID, process: Self.launchID, texts: texts)
        queuedDraftData = drafts.isEmpty ? nil : try PropertyListEncoder().encode(drafts)
    }

    @MainActor func recoverInterruptedInputs() throws {
        guard let data = queuedDraftData else { return }
        var drafts = try PropertyListDecoder().decode([String: QueuedDraft].self, from: data)
        let interrupted = drafts.keys.sorted().filter { drafts[$0]?.device == Self.draftDeviceID && drafts[$0]?.process != Self.launchID }
        guard !interrupted.isEmpty else { return }
        let texts = interrupted.flatMap { drafts.removeValue(forKey: $0)?.texts ?? [] }
        let remaining = drafts.isEmpty ? nil : try PropertyListEncoder().encode(drafts)
        input = (texts + [input ?? ""]).filter { !$0.isEmpty }.joined(separator: "\n\n")
        queuedDraftData = remaining
        try modelContext?.save()
    }
}
