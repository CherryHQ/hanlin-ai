//
//  MainTabView.swift
//  AI_HLY
//
//  Created by 哆啦好多梦 on 10/2/25.
//

import SwiftUI
import SwiftData
import HLFoundation

struct MainTabView: View {
    
    @Environment(\.modelContext) private var context
    @State private var chatToOpen: ChatRecords?
    @State private var failedHandoff: HandoffTarget?
    @State private var handoffError: String?
    @Binding var deepLinkTarget: String?
    @Binding var handoffRequest: HandoffTarget?
    @Binding var shareTaskID: UUID?
    @State private var outputToOpen: WorkspaceOutputEntity?
    @State private var documentToOpen: UUID?
    @State private var selectedTab: Int = 0
    @State private var hideTabBar: Bool = false
    
    var body: some View {
        // 使用系统原生的TabView
        TabView(selection: $selectedTab) {
            // 第一个Tab: ListView
            ListView(chatToOpen: $chatToOpen)
                .tabItem {
                    Label("列表", systemImage: "list.bullet")
                }
                .tag(0)
            
            // 第二个Tab: VisionView
            VisionView(selectedTab: $selectedTab)
                .toolbar(.hidden, for: .tabBar)
                .tabItem {
                    Label("视觉", systemImage: "eye")
                }
                .tag(1)
            
            // 第三个Tab: KnowledgeListView
            KnowledgeListView(documentToOpen: $documentToOpen)
                .tabItem {
                    Label("知识库", systemImage: "books.vertical")
                }
                .tag(2)
            
            // 第四个Tab: ModelsView
            ModelsView()
                .tabItem {
                    Label("模型", systemImage: "square.stack.3d.up")
                }
                .tag(3)
            
            // 第五个Tab: SettingsView
            SettingsView()
                .tabItem {
                    Label("设置", systemImage: "gearshape")
                }
                .tag(4)
        }
        .animation(.easeInOut(duration: 0.4), value: selectedTab)
        .onReceive(NotificationCenter.default.publisher(for: .hideTabBar)) { notification in
            if let isHidden = notification.object as? Bool {
                hideTabBar = isHidden
            }
        }
        .sheet(item: $outputToOpen) { WorkspaceOutputView(output: $0) }
        .onReceive(ArtifactNavigation.shared.$output.compactMap { $0 }) { output in
            outputToOpen = output
            ArtifactNavigation.shared.output = nil
        }
        .onReceive(ArtifactNavigation.shared.$document.compactMap { $0 }) { id in
            documentToOpen = id
            selectedTab = 2
            ArtifactNavigation.shared.document = nil
        }
        .task(id: handoffRequest) {
            guard let target = handoffRequest else { return }
            failedHandoff = nil
            handoffError = nil
            do {
                let destination = try await HandoffDestination.resolve(target, context: context)
                try Task.checkCancellation()
                switch destination {
                case .chat(let chat):
                    outputToOpen = nil
                    selectedTab = 0
                    chatToOpen = chat
                case .document(let doc):
                    outputToOpen = nil
                    selectedTab = 2
                    documentToOpen = doc.id
                case .output(let output):
                    outputToOpen = output
                case nil:
                    failedHandoff = target
                    handoffError = target.kind == .output ? String(localized: "此设备的工作区中没有这份运行结果。") : String(localized: "此设备尚未找到这项内容。同步完成后可以重试。")
                }
            } catch {
                guard !Task.isCancelled else { return }
                failedHandoff = target
                handoffError = error.localizedDescription
            }
            handoffRequest = nil
        }
        .alert("接力", isPresented: Binding(get: { handoffError != nil }, set: { if !$0 { handoffError = nil } })) {
            Button("重试") { handoffRequest = failedHandoff }
            Button("取消", role: .cancel) {}
        } message: { Text(verbatim: handoffError ?? "") }
        .onChange(of: deepLinkTarget, initial: true) {
            if deepLinkTarget == "vision" {
                selectedTab = 1
                deepLinkTarget = nil // 清除状态，避免重复跳转
            }
        }
        .task(id: shareTaskID) {
            guard let id = shareTaskID else { return }
            defer { shareTaskID = nil }
            guard let task = try? PendingShareTaskStore.shared().consume(id) else { return }
            let draft = task.composedDraft
            let title = draft.isEmpty ? String(localized: "新对话") : String(draft.prefix(24))
            let record = ChatRecords(name: title, type: "chat", description: String(draft.prefix(90)))
            record.input = draft
            context.insert(record)
            try? context.save()
            selectedTab = 0
            chatToOpen = record
        }
        // background修饰符对于TabView不是必需的，但保留以防有特定需要
        .background(Color(.systemBackground))
    }
}

extension Notification.Name {
    static let openVisionView = Notification.Name("openVisionView")
    static let hideTabBar = Notification.Name("hideTabBar")
}

// 毛玻璃背景封装组件
struct BlurView: UIViewRepresentable {
    let style: UIBlurEffect.Style
    
    func makeUIView(context: Context) -> UIVisualEffectView {
        let view = UIVisualEffectView(effect: UIBlurEffect(style: style))
        return view
    }
    
    func updateUIView(_ uiView: UIVisualEffectView, context: Context) {}
}

// Custom glass effect view that works on earlier iOS versions
struct GlassView: View {
    let style: UIBlurEffect.Style
    
    var body: some View {
        Group {
            if #available(iOS 26.0, *) {
                Rectangle()
                    .fill(Color.clear)
                    .glassEffect(in: .rect(cornerRadius: 26))
            } else {
                // Fallback implementation for earlier iOS versions
                BlurView(style: style)
            }
        }
        .allowsHitTesting(false)
    }
}
