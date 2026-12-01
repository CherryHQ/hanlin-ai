import AuthenticationServices
import SwiftUI
import SwiftData
import HLFoundation
import HLMCP
import HLRuntime

struct MCPServersView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \HLMCPServer.name) private var servers: [HLMCPServer]
    @State private var adding = false
    @State private var error = ""

    var body: some View {
        List {
            ForEach(servers) { server in
                NavigationLink(server.name) { MCPServerToolsView(server: server) }
            }
            .onDelete { offsets in
                do {
                    for index in offsets {
                        let server = servers[index]
                        if server.usesBearerToken { try HLMCPServer.credentials.remove(server.credentialAccount) }
                        if server.usesOAuth { try HLMCPServer.credentials.remove(server.oauthAccount) }
                        context.delete(server)
                    }
                    try context.save()
                } catch { self.error = error.localizedDescription }
            }
            if !error.isEmpty { Text(verbatim: error) }
            Button("添加 MCP 服务器", systemImage: "plus") { adding = true }
        }
        .navigationTitle("MCP 服务器")
        .sheet(isPresented: $adding) { MCPServerForm() }
    }
}

private struct MCPServerForm: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var endpoint = ""
    @State private var token = ""
    @State private var error = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("服务器名称", text: $name)
                TextField("HTTPS Endpoint", text: $endpoint)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                SecureField("Bearer Token（可选）", text: $token).textInputAutocapitalization(.never)
                if !error.isEmpty { Text(verbatim: error) }
            }
            .navigationTitle("添加 MCP 服务器")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let server = HLMCPServer(name: name, endpoint: endpoint)
                        do {
                            server.usesBearerToken = !token.isEmpty
                            if server.usesBearerToken { try HLMCPServer.credentials.set(Data(token.utf8), for: server.credentialAccount) }
                            context.insert(server)
                            do { try context.save() }
                            catch {
                                context.delete(server)
                                try? HLMCPServer.credentials.remove(server.credentialAccount)
                                throw error
                            }
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              URL(string: endpoint).map(MCPClient.accepts) != true)
                }
            }
        }
    }
}

private struct MCPServerToolsView: View {
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @Environment(\.modelContext) private var context
    @Bindable var server: HLMCPServer
    @State private var client: MCPClient?
    @State private var error = ""
    @State private var attempt = UUID()
    @State private var replacementToken = ""
    @State private var authenticating = false
    @State private var manualClientID = ""

    var body: some View {
        List {
            Text(verbatim: server.endpoint).font(.footnote)
            Picker("聊天工具", selection: $server.chatMode) {
                Text("按需发现").tag("deferred")
                Text("直接提供").tag("direct")
                Text("代码模式").tag("codemode")
                Text("关闭").tag("off")
            }
            Section("身份认证") {
                Button {
                    Task { await signInWithOAuth() }
                } label: {
                    if authenticating {
                        ProgressView("正在完成 OAuth 授权…")
                    } else {
                        Label(server.usesOAuth ? "重新进行 OAuth 2.1 授权" : "使用 OAuth 2.1 登录", systemImage: "person.badge.key")
                    }
                }
                .disabled(authenticating)
                if server.usesOAuth {
                    Button("清除 OAuth 凭据", role: .destructive) {
                        do {
                            try HLMCPServer.credentials.remove(server.oauthAccount)
                            server.usesOAuth = false
                            try context.save()
                            client = nil
                            attempt = UUID()
                        } catch { self.error = error.localizedDescription }
                    }
                }
            }
            if let client {
                if client.capabilities["tools"] != nil {
                    Section("工具") {
                        MCPReadView(load: { try await client.listTools() }) { tools in
                            if tools.isEmpty { Text("此服务器未提供工具") }
                            ForEach(tools, id: \.name) { tool in
                                NavigationLink(tool.name) { MCPToolView(tool: tool, client: client) }
                            }
                        }
                    }
                }
                if client.capabilities["resources"] != nil {
                    NavigationLink("服务器资源") {
                        List {
                            MCPReadView(load: { try await client.listResources() }) { resources in
                                if resources.isEmpty { Text("没有可用资源") }
                                ForEach(resources, id: \.uri) { resource in
                                    NavigationLink(resource.title ?? resource.name) {
                                        MCPResourceView(resource: resource, client: client)
                                    }
                                }
                            }
                        }
                        .navigationTitle("服务器资源")
                    }
                }
                if client.capabilities["prompts"] != nil {
                    NavigationLink("服务器提示词") {
                        List {
                            MCPReadView(load: { try await client.listPrompts() }) { prompts in
                                if prompts.isEmpty { Text("没有可用提示词") }
                                ForEach(prompts, id: \.name) { prompt in
                                    NavigationLink(prompt.title ?? prompt.name) { MCPPromptView(prompt: prompt, client: client) }
                                }
                            }
                        }
                        .navigationTitle("服务器提示词")
                    }
                }
            } else if error.isEmpty { ProgressView() }
            else {
                Text(verbatim: error)
                if server.usesBearerToken {
                    SecureField("Bearer Token", text: $replacementToken).textInputAutocapitalization(.never)
                }
                Button("重新连接") {
                    do {
                        if !replacementToken.isEmpty {
                            try HLMCPServer.credentials.set(Data(replacementToken.utf8), for: server.credentialAccount)
                            replacementToken = ""
                        }
                        attempt = UUID()
                    } catch { self.error = error.localizedDescription }
                }
            }
        }
        .navigationTitle(server.name)
        .task(id: attempt) {
            error = ""
            do {
                guard let url = URL(string: server.endpoint) else { throw MCPClient.Failure.invalidEndpoint }
                let token: String?
                if let account = server.activeCredentialAccount {
                    do {
                        token = try await HLMCPServer.resolveBearer(for: account)
                    } catch {
                        self.error = server.usesOAuth
                            ? String(localized: "OAuth 凭据不可用，请重新授权。")
                            : String(localized: "请在本机输入服务器令牌。")
                        return
                    }
                } else {
                    token = nil
                }
                let connection = try await MCPClient.connect(endpoint: url, bearer: token)
                try Task.checkCancellation()
                client = connection
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }

    @MainActor
    private func signInWithOAuth() async {
        guard let url = URL(string: server.endpoint), MCPClient.accepts(url) else {
            error = MCPClient.Failure.invalidEndpoint.localizedDescription
            return
        }
        authenticating = true
        defer { authenticating = false }
        error = ""
        do {
            let discovery = try await MCPOAuth.discover(endpoint: url)
            let clientID: String
            if !manualClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                clientID = manualClientID.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                clientID = try await MCPOAuth.registerClient(
                    metadata: discovery.server,
                    redirectURI: HLMCPServer.oauthRedirectURI
                )
            }
            let pkce = MCPOAuth.PKCE.generate()
            let authURL = try MCPOAuth.authorizationURL(
                metadata: discovery.server,
                clientID: clientID,
                redirectURI: HLMCPServer.oauthRedirectURI,
                pkce: pkce,
                resource: discovery.resource,
                scopes: discovery.scopes
            )
            let callbackURL = try await webAuthenticationSession.authenticate(
                using: authURL,
                callback: .customScheme(HLMCPServer.oauthCallbackScheme),
                preferredBrowserSession: .shared,
                additionalHeaderFields: [:]
            )
            let code = try MCPOAuth.parseCallback(url: callbackURL, expectedState: pkce.state)
            let tokenSet = try await MCPOAuth.exchangeCode(
                code: code,
                metadata: discovery.server,
                clientID: clientID,
                redirectURI: HLMCPServer.oauthRedirectURI,
                pkce: pkce,
                resource: discovery.resource
            )
            try HLMCPServer.credentials.set(JSONEncoder().encode(tokenSet), for: server.oauthAccount)
            server.usesOAuth = true
            try context.save()
            client = nil
            attempt = UUID()
        } catch {
            if !Task.isCancelled {
                self.error = error.localizedDescription
            }
        }
    }
}

private struct MCPToolView: View {
    let tool: MCPClient.Tool
    let client: MCPClient
    @State private var arguments = "{}"
    @State private var invocation: UUID?
    @State private var running = false
    @State private var result: MCPClient.ToolOutput?
    @State private var error = ""

    private var schemaText: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(tool.inputSchema) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    var body: some View {
        Form {
            if let description = tool.description { Text(verbatim: description) }
            DisclosureGroup("参数定义") {
                Text(verbatim: schemaText).font(.caption.monospaced()).textSelection(.enabled)
            }
            Section("工具参数（JSON）") {
                TextEditor(text: $arguments).font(.body.monospaced()).frame(minHeight: 100)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Button("调用工具") { running = true; invocation = UUID() }.disabled(running)
            if running { ProgressView() }
            if !error.isEmpty { Text(verbatim: error).textSelection(.enabled) }
            if let result {
                Section(result.isError ? "工具执行失败" : "工具结果") {
                    Text(verbatim: result.preview).textSelection(.enabled)
                    if let file = result.file {
                        ShareLink(item: URL.documentsDirectory.appending(path: file)) { Label("分享完整结果", systemImage: "square.and.arrow.up") }
                    }
                }
            }
        }
        .navigationTitle(tool.name)
        .task(id: invocation) {
            guard invocation != nil else { return }
            defer { running = false; invocation = nil }
            error = ""
            result = nil
            do {
                let values = try JSONDecoder().decode([String: JSONValue].self, from: Data(arguments.utf8))
                result = try await client.callTool(tool.name, arguments: values, workspace: .local)
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}

private struct MCPReadView<Value: Sendable, Content: View>: View {
    let load: () async throws -> Value
    @ViewBuilder let content: (Value) -> Content
    @State private var value: Value?
    @State private var error = ""

    var body: some View {
        if let value {
            content(value)
        } else if error.isEmpty {
            ProgressView().task {
                do {
                    let result = try await load()
                    try Task.checkCancellation()
                    value = result
                } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
            }
        } else {
            Text(verbatim: error)
            Button("重试") { error = "" }
        }
    }
}

private struct MCPResourceView: View {
    let resource: MCPClient.Resource
    let client: MCPClient

    var body: some View {
        List {
            MCPReadView(load: { try await client.readResource(uri: resource.uri) }) { contents in
                if contents.isEmpty { Text("资源为空") }
                ForEach(Array(contents.enumerated()), id: \.offset) { _, item in
                    Section {
                        if let text = item.text { Text(verbatim: text).textSelection(.enabled) }
                        if let blob = item.blob {
                            ShareLink(item: blob, preview: SharePreview(item.uri)) {
                                Label("分享资源文件", systemImage: "square.and.arrow.up")
                            }
                        }
                    } header: { Text(verbatim: item.uri) }
                }
            }
        }
        .navigationTitle(resource.title ?? resource.name)
    }
}

private struct MCPPromptView: View {
    let prompt: MCPClient.Prompt
    let client: MCPClient
    @State private var arguments: [String: String] = [:]
    @State private var submitted: [String: String]?
    @State private var revision = UUID()

    var body: some View {
        Form {
            if let description = prompt.description { Text(verbatim: description) }
            ForEach(prompt.arguments ?? [], id: \.name) { argument in
                Section {
                    TextField(argument.name, text: Binding(get: { arguments[argument.name] ?? "" },
                                                           set: { arguments[argument.name] = $0 }), axis: .vertical)
                } header: {
                    Text(verbatim: argument.name + (argument.required == true ? " *" : ""))
                } footer: {
                    if let help = argument.description { Text(verbatim: help) }
                }
            }
            Button("获取提示词") {
                submitted = arguments.filter { !$0.value.isEmpty }
                revision = UUID()
            }
            .disabled((prompt.arguments ?? []).contains { $0.required == true && arguments[$0.name, default: ""].isEmpty })
            if let submitted {
                MCPReadView(load: { try await client.getPrompt(name: prompt.name, arguments: submitted) }) { messages in
                    if messages.isEmpty { Text("提示词为空") }
                    ForEach(Array(messages.enumerated()), id: \.offset) { _, message in
                        Section {
                            if case .string("text") = message.content["type"], case .string(let text) = message.content["text"] {
                                Text(verbatim: text).textSelection(.enabled)
                            } else if let data = try? JSONEncoder().encode(message.content) {
                                ShareLink(item: data, preview: SharePreview(message.role)) {
                                    Label("分享消息内容", systemImage: "square.and.arrow.up")
                                }
                            }
                        } header: { Text(verbatim: message.role) }
                    }
                }
                .id(revision)
            }
        }
        .navigationTitle(prompt.title ?? prompt.name)
    }
}
