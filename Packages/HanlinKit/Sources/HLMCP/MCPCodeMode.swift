import Foundation
import HLFoundation
import HLRuntime
import WebKit

/// Executes a bounded JavaScript snippet inside an isolated WebKit WebContent process + Web Worker
/// with strict offline CSP (`connect-src 'none'`) and an async `mcp` bridge.
/// Infinite loops are forcibly terminated via `Worker.terminate()` and WebView teardown.
public enum MCPCodeMode {
    public static let maxCallsPerScript = 16
    public static let maxPreviewBytes = 20_480

    public enum Failure: LocalizedError, Equatable {
        case invalidScript
        case callLimitExceeded(Int)
        case timedOut
        case jsException(String)

        public var errorDescription: String? {
            switch self {
            case .invalidScript: "Empty or invalid JavaScript code."
            case .callLimitExceeded(let max): "MCP codemode exceeded the maximum of \(max) tool calls."
            case .timedOut: "MCP codemode execution timed out."
            case .jsException(let message): "JavaScript error: \(message)"
            }
        }
    }

    public static func run(
        code: String,
        client: MCPClient,
        tools: [MCPClient.Tool],
        workspace: RunWorkspace?,
        timeout: Duration = .seconds(10),
        maxCalls: Int = maxCallsPerScript
    ) async throws -> MCPClient.ToolOutput {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Failure.invalidScript }

        let result = try await MCPCodeModeWorker.run(
            code: trimmed,
            client: client,
            tools: tools,
            timeout: timeout,
            maxCalls: maxCalls
        )
        if result.isError {
            return MCPClient.ToolOutput(preview: result.text, isError: true, file: nil, temporaryOriginal: nil)
        }
        return try await formatOutput(result.text, workspace: workspace)
    }

    private static func formatOutput(_ text: String, workspace: RunWorkspace?) async throws -> MCPClient.ToolOutput {
        let bytes = Data(text.utf8)
        guard bytes.count > maxPreviewBytes else {
            return MCPClient.ToolOutput(preview: text, isError: false, file: nil, temporaryOriginal: nil)
        }
        let file = try await workspace?.saveToolOutput(text)
        let marker = "\n[… " + (file ?? "temporary result") + " …]\n"
        let half = max(0, (maxPreviewBytes - marker.utf8.count) / 2)
        let head = utf8Prefix(bytes, maxBytes: half)
        let tail = utf8Suffix(bytes, maxBytes: half)
        let preview = head + marker + tail
        return MCPClient.ToolOutput(preview: preview, isError: false, file: file, temporaryOriginal: file == nil ? text : nil)
    }

    private static func utf8Prefix(_ data: Data, maxBytes: Int) -> String {
        var end = min(maxBytes, data.count)
        while end > 0 && (data[end - 1] & 0b1100_0000) == 0b1000_0000 { end -= 1 }
        if end > 0, String(data: data.prefix(end), encoding: .utf8) == nil { end -= 1 }
        return String(decoding: data.prefix(end), as: UTF8.self)
    }

    private static func utf8Suffix(_ data: Data, maxBytes: Int) -> String {
        var start = max(0, data.count - maxBytes)
        while start < data.count && (data[start] & 0b1100_0000) == 0b1000_0000 { start += 1 }
        return String(decoding: data.suffix(from: start), as: UTF8.self)
    }
}

@MainActor
private final class MCPCodeModeWorker: NSObject, WKNavigationDelegate, WKScriptMessageHandlerWithReply {
    struct RunResult: Sendable {
        let text: String
        let isError: Bool
    }

    private let code: String
    private let client: MCPClient
    private let tools: [MCPClient.Tool]
    private let allowedNames: Set<String>
    private let executionTimeout: Duration
    private let maxCalls: Int
    private let webView: WKWebView

    private var callCount = 0
    private var continuation: CheckedContinuation<RunResult, Error>?
    private var watchdog: Task<Void, Never>?

    private init(code: String, client: MCPClient, tools: [MCPClient.Tool], timeout: Duration, maxCalls: Int) {
        self.code = code
        self.client = client
        self.tools = tools
        self.allowedNames = Set(tools.map(\.name))
        self.executionTimeout = timeout
        self.maxCalls = maxCalls

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        if #available(macOS 14, iOS 17, *) {
            configuration.preferences.inactiveSchedulingPolicy = .none
        }
        self.webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
    }

    static func run(
        code: String,
        client: MCPClient,
        tools: [MCPClient.Tool],
        timeout: Duration,
        maxCalls: Int
    ) async throws -> RunResult {
        let runner = MCPCodeModeWorker(code: code, client: client, tools: tools, timeout: timeout, maxCalls: maxCalls)
        return try await runner.start()
    }

    private func start() async throws -> RunResult {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                webView.navigationDelegate = self
                webView.configuration.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "hlMCPCall")
                armDeadline(.seconds(20))
                webView.loadHTMLString("""
                    <!doctype html><meta http-equiv="Content-Security-Policy"
                    content="default-src 'none'; script-src 'unsafe-eval'; worker-src blob:; connect-src 'none'">
                    """, baseURL: nil)
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard continuation != nil else { return }
        armDeadline(executionTimeout)
        let toolList: [[String: String]] = tools.map { ["name": $0.name, "description": $0.description ?? ""] }
        let payload: [String: Any] = ["source": code, "tools": toolList]
        webView.callAsyncJavaScript(
            Self.driver,
            arguments: ["payload": payload, "workerCode": Self.worker],
            in: nil,
            in: .page
        ) { [weak self] result in
            switch result {
            case .failure(let error):
                self?.finish(.failure(error))
            case .success(let value):
                guard let record = value as? [String: Any],
                      let text = record["text"] as? String,
                      let isError = record["isError"] as? Bool else {
                    self?.finish(.failure(URLError(.cannotParseResponse)))
                    return
                }
                self?.finish(.success(RunResult(text: text, isError: isError)))
            }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(.failure(URLError(.networkConnectionLost)))
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) async -> (Any?, String?) {
        guard continuation != nil, message.frameInfo.isMainFrame,
              let body = message.body as? [String: Any],
              let name = body["name"] as? String else {
            return (["isError": true, "text": "Invalid MCP bridge request."], nil)
        }
        guard allowedNames.isEmpty || allowedNames.contains(name) else {
            return (["isError": true, "text": "Unknown MCP tool: \(name)"], nil)
        }
        guard callCount < maxCalls else {
            return (["isError": true, "text": MCPCodeMode.Failure.callLimitExceeded(maxCalls).localizedDescription], nil)
        }
        callCount += 1

        let argsJSON = body["argsJSON"] as? String ?? "{}"
        let parsedArgs: [String: JSONValue]
        if argsJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parsedArgs = [:]
        } else if let decoded = try? JSONDecoder().decode([String: JSONValue].self, from: Data(argsJSON.utf8)) {
            parsedArgs = decoded
        } else {
            return (["isError": true, "text": "Invalid JSON object arguments for tool \(name)."], nil)
        }

        do {
            let output = try await client.callTool(name, arguments: parsedArgs, workspace: nil)
            let text = output.temporaryOriginal ?? output.preview
            return (["isError": output.isError, "text": text], nil)
        } catch {
            return (["isError": true, "text": error.localizedDescription], nil)
        }
    }

    private func armDeadline(_ timeout: Duration) {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            self?.finish(.failure(MCPCodeMode.Failure.timedOut))
        }
    }

    private func finish(_ result: Result<RunResult, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        watchdog?.cancel()
        watchdog = nil
        webView.evaluateJavaScript("globalThis.activeWorker?.terminate()", in: nil, in: .page, completionHandler: nil)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "hlMCPCall", contentWorld: .page)
        webView.navigationDelegate = nil
        webView.stopLoading()
        continuation.resume(with: result)
    }

    private static let driver = """
    const url = URL.createObjectURL(new Blob([workerCode], { type: "text/javascript" }));
    try {
        const worker = new Worker(url);
        globalThis.activeWorker = worker;
        return await new Promise((resolve) => {
            worker.onerror = event => resolve({ text: event.message || "JavaScript error", isError: true });
            worker.onmessage = async event => {
                const value = event.data;
                if (value?.type === "mcp_call") {
                    try {
                        const reply = await globalThis.webkit.messageHandlers.hlMCPCall.postMessage({
                            name: value.name,
                            argsJSON: value.argsJSON
                        });
                        worker.postMessage({
                            type: "mcp_reply",
                            id: value.id,
                            isError: Boolean(reply?.isError),
                            text: String(reply?.text ?? "")
                        });
                    } catch (err) {
                        worker.postMessage({
                            type: "mcp_reply",
                            id: value.id,
                            isError: true,
                            text: String(err)
                        });
                    }
                    return;
                }
                if (typeof value?.text === "string" && typeof value?.isError === "boolean") {
                    resolve({ text: value.text.slice(0, 65536), isError: value.isError });
                }
            };
            worker.postMessage(payload);
        });
    } finally {
        globalThis.activeWorker?.terminate();
        URL.revokeObjectURL(url);
    }
    """

    private static let worker = #"""
    let nextCallID = 1;
    const pendingCalls = new Map();

    onmessage = async (event) => {
        const data = event.data;
        if (data?.type === "mcp_reply") {
            const entry = pendingCalls.get(data.id);
            if (entry) {
                pendingCalls.delete(data.id);
                if (data.isError) {
                    entry.reject(new Error(data.text || "MCP tool error"));
                } else {
                    try { entry.resolve(JSON.parse(data.text)); }
                    catch (_) { entry.resolve(data.text); }
                }
            }
            return;
        }

        const { source, tools } = data;
        let output = "";
        const format = value => {
            if (typeof value === "string") return value;
            try { return JSON.stringify(value, null, 2) ?? String(value); } catch { return String(value); }
        };
        const write = (...values) => {
            if (output.length < 65536) {
                output = (output + (output ? "\n" : "") + values.map(format).join(" ")).slice(0, 65536);
            }
        };
        self.console = { log: write, info: write, warn: write, error: write, debug: write };
        const frozenTools = Object.freeze((tools || []).map(t => Object.freeze({ name: t.name, description: t.description })));
        self.mcp = Object.freeze({
            tools: () => frozenTools,
            call: (name, args) => new Promise((resolve, reject) => {
                const id = nextCallID++;
                pendingCalls.set(id, { resolve, reject });
                postMessage({ type: "mcp_call", id, name: String(name), argsJSON: JSON.stringify(args || {}) });
            })
        });

        try {
            const AsyncFunction = Object.getPrototypeOf(async function(){}).constructor;
            const fn = new AsyncFunction(source);
            const result = await fn();
            if (result !== undefined && result !== null) write(result);
            postMessage({ text: output, isError: false });
        } catch (error) {
            write(String(error));
            postMessage({ text: output, isError: true });
        }
    };
    """#
}
