//
//  App.swift
//  AI_HLY
//
//  Created by zhiyuan20002 on 3/2/25.
//

import SwiftUI
import SwiftData
import AppIntents
import HLModels
import HLFoundation

// MARK: - 安全数组访问扩展
extension Collection {
    /// 安全下标访问，越界时返回 nil 而非崩溃
    subscript(safe index: Index) -> Element? {
        return indices.contains(index) ? self[index] : nil
    }
}

extension MutableCollection {
    /// 安全下标访问（可变集合），越界时返回 nil
    subscript(safe index: Index) -> Element? {
        get {
            return indices.contains(index) ? self[index] : nil
        }
        set {
            if indices.contains(index), let newValue = newValue {
                self[index] = newValue
            }
        }
    }
}

class AppDataManager: ObservableObject {

    let modelContainer: ModelContainer
    
    static let storage = Result {
        // 配置 CloudKit 数据库（.automatic 自动选择）
        let config = ModelConfiguration(isStoredInMemoryOnly: false, cloudKitDatabase: .automatic)
        return try ModelContainer(
            for: ChatMessages.self,
            APIKeys.self,
            SearchKeys.self,
            AllModels.self,
            ChatRecords.self,
            UserInfo.self,
            PromptRepo.self,
            HLSkillRecord.self,
            KnowledgeRecords.self,
            KnowledgeChunk.self,
            MemoryArchive.self,
            TranslationDic.self,
            ToolKeys.self,
            HLMCPServer.self,
            configurations: config
        )
    }

    init() {
        do { modelContainer = try Self.storage.get() }
        catch {
            fatalError("无法初始化 ModelContainer: \(error)")
        }
    }
    
    private var didPreload = false

    // 异步预加载所有数据
    @MainActor func preloadDataIfNeeded() {
        guard !didPreload else { return }
        didPreload = true
        let context = modelContainer.mainContext
        // 确保模型数据优先加载完成
        preloadModelDataIfNeeded(context: context)
        preloadAPIKeysIfNeeded(context: context)
        preloadSearchKeysIfNeeded(context: context)
        preloadToolKeysIfNeeded(context: context)
        preloadUserInfoIfNeeded(context: context)
        preloadPromptIfNeeded(context: context)
        clearOrphanData(context: context)
    }
}

@main
struct MyApp: App {
    @MainActor @StateObject private var appDataManager = AppDataManager()
    
    init() {
        ShortcutCatalog.updateAppShortcutParameters()
        ApprovalNotificationCenter.shared.configure()
    }

    var body: some Scene {
        WindowGroup(for: UUID.self) { $sessionID in
            HanlinSceneRoot(sessionID: sessionID)
                .modifier(ArtifactIndexObserver())
                .modelContainer(appDataManager.modelContainer)
                .task {
                    appDataManager.preloadDataIfNeeded()
                    await ModelCatalogUpdates.shared.refreshIfNeeded()
                }
        }
        .commands { ConversationCommands() }
    }
}

private struct HanlinSceneRoot: View {
    let sessionID: UUID?
    @State private var deepLinkTarget: String?
    @State private var showingMainTabs = false
    @State private var handoffRequest: HandoffTarget?
    @State private var shareTaskID: UUID?
    @ObservedObject private var biometricLock = AppBiometricLock.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows

    var body: some View {
        ZStack {
            Group {
                if let sessionID, !showingMainTabs {
                    ConversationWindow(sessionID: sessionID)
                } else {
                    MainTabView(deepLinkTarget: $deepLinkTarget, handoffRequest: $handoffRequest, shareTaskID: $shareTaskID)
                }
            }
            if biometricLock.isLocked {
                BiometricLockOverlay(lock: biometricLock)
                    .transition(.opacity)
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background {
                biometricLock.lockIfEnabled()
            } else if newPhase == .active, shareTaskID == nil,
                      let pending = PendingShareTaskStore.shared().list().first {
                showingMainTabs = true
                shareTaskID = pending.id
            }
        }
        .onContinueUserActivity(HandoffTarget.activityType) { activity in
            guard let target = HandoffTarget(activity: activity) else { return }
            if sessionID != nil, !showingMainTabs, target.kind == .chat, supportsMultipleWindows {
                openWindow(value: target.id)
            } else {
                showingMainTabs = true
                handoffRequest = target
            }
        }
        .onOpenURL { url in
            if url.host == "openVisionView" {
                showingMainTabs = true
                deepLinkTarget = "vision"
            } else if let id = PendingShareTaskStore.parseShareTaskID(from: url) {
                showingMainTabs = true
                shareTaskID = id
            } else if url.scheme?.lowercased() == PendingShareTaskStore.deepLinkScheme,
                      url.host?.lowercased() == "ask" {
                let prompt = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "prompt" })?.value ?? ""
                let task = PendingShareTask(prompt: prompt, origin: .widget)
                if (try? PendingShareTaskStore.shared().enqueue(task)) != nil {
                    showingMainTabs = true
                    shareTaskID = task.id
                }
            }
        }
    }
}

struct ConversationWindow: View {
    @Query private var records: [ChatRecords]

    init(sessionID: UUID) {
        _records = Query(filter: #Predicate<ChatRecords> { $0.id == sessionID })
    }

    var body: some View {
        NavigationStack {
            if let record = records.first {
                ChatViewWrapper(chatRecord: record)
                    .id(record.persistentModelID)
            } else {
                ContentUnavailableView("此设备尚未找到这项内容。同步完成后可以重试。", systemImage: "bubble.left")
            }
        }
    }
}
