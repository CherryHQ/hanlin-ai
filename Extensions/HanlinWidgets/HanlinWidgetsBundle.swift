import ActivityKit
import AppIntents
import HLFoundation
import SwiftUI
import WidgetKit

@main
struct HanlinWidgetsBundle: WidgetBundle {
    var body: some Widget {
        HanlinQuickAskWidget()
        HanlinControlCenterWidget()
        HanlinRunLiveActivity()
    }
}

// MARK: - Home Screen Widget

struct HanlinQuickAskEntry: TimelineEntry {
    let date: Date
    let pendingCount: Int
}

struct HanlinQuickAskProvider: TimelineProvider {
    func placeholder(in context: Context) -> HanlinQuickAskEntry {
        HanlinQuickAskEntry(date: .now, pendingCount: 0)
    }

    func getSnapshot(in context: Context, completion: @escaping (HanlinQuickAskEntry) -> Void) {
        let count = PendingShareTaskStore.shared().list().count
        completion(HanlinQuickAskEntry(date: .now, pendingCount: count))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HanlinQuickAskEntry>) -> Void) {
        let count = PendingShareTaskStore.shared().list().count
        let entry = HanlinQuickAskEntry(date: .now, pendingCount: count)
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(1800))))
    }
}

struct HanlinQuickAskWidget: Widget {
    let kind = "HanlinQuickAskWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: HanlinQuickAskProvider()) { entry in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "sparkles")
                        .foregroundStyle(.tint)
                    Text("翰林院")
                        .font(.headline)
                }
                Text(entry.pendingCount > 0 ? "有 \(entry.pendingCount) 条待处理任务" : "口袋里的私人 Agent")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Link(destination: URL(string: "hanlin://ask?prompt=")!) {
                        Label("问翰林", systemImage: "bubble.left")
                            .font(.caption2.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(.tint.opacity(0.15), in: Capsule())
                    }
                    Link(destination: URL(string: "AI-Hanlin://openVisionView")!) {
                        Label("视觉", systemImage: "eye")
                            .font(.caption2.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(.secondary.opacity(0.15), in: Capsule())
                    }
                }
            }
            .padding()
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("快捷问翰林")
        .description("一键发起对话或打开实时视觉分析。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Control Center ControlWidget (iOS 18+)

struct OpenHanlinControlIntent: AppIntent {
    static let title: LocalizedStringResource = "打开翰林院"
    static let openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        .result()
    }
}

struct HanlinControlCenterWidget: ControlWidget {
    let kind = "HanlinControlCenterWidget"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: kind) {
            ControlWidgetButton(action: OpenHanlinControlIntent()) {
                Label("问翰林", systemImage: "sparkles")
            }
        }
        .displayName("问翰林")
        .description("从控制中心快速启动翰林院。")
    }
}

// MARK: - Dynamic Island & Lock Screen Live Activity

struct HanlinRunLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RunActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: context.state.awaitingApproval ? "exclamationmark.shield.fill" : "sparkles")
                        .foregroundStyle(context.state.awaitingApproval ? .orange : .blue)
                    Text(context.attributes.title)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    Text(context.state.status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                ProgressView(value: context.state.progress)
                    .tint(context.state.awaitingApproval ? .orange : .blue)
            }
            .padding()
            .activityBackgroundTint(.black.opacity(0.8))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: context.state.awaitingApproval ? "exclamationmark.shield.fill" : "sparkles")
                        .foregroundStyle(context.state.awaitingApproval ? .orange : .blue)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(Int(context.state.progress * 100))%")
                        .font(.caption.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.attributes.title)
                            .font(.subheadline.bold())
                            .lineLimit(1)
                        Text(context.state.status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        ProgressView(value: context.state.progress)
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.awaitingApproval ? "exclamationmark.shield.fill" : "sparkles")
                    .foregroundStyle(context.state.awaitingApproval ? .orange : .blue)
            } compactTrailing: {
                Text("\(Int(context.state.progress * 100))%")
                    .font(.caption2.monospacedDigit())
            } minimal: {
                Image(systemName: context.state.awaitingApproval ? "exclamationmark.shield.fill" : "sparkles")
            }
        }
    }
}
