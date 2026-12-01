import SwiftUI

extension FocusedValues {
    @Entry var newConversation: (() -> Void)?
    @Entry var sendConversationMessage: (() -> Void)?
    @Entry var stopConversationResponse: (() -> Void)?
    @Entry var openConversationCanvas: (() -> Void)?
}

struct ConversationCommands: Commands {
    @FocusedValue(\.newConversation) private var newConversation
    @FocusedValue(\.sendConversationMessage) private var sendMessage
    @FocusedValue(\.stopConversationResponse) private var stopResponse
    @FocusedValue(\.openConversationCanvas) private var openCanvas

    var body: some Commands {
        CommandMenu("会话") {
            Button("新建对话") { newConversation?() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(newConversation == nil)
            Divider()
            Button("发送消息") { sendMessage?() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(sendMessage == nil)
            Button("停止回复") { stopResponse?() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(stopResponse == nil)
            Divider()
            Button("打开画布") { openCanvas?() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(openCanvas == nil)
        }
    }
}
