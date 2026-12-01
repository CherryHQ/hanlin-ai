import Foundation
import WebKit

public struct CodeRuntimeOutput: Sendable {
    public let text: String
    public let isError: Bool
    public let imageData: Data?
}

public enum JavaScriptRuntime {
    public typealias Output = CodeRuntimeOutput

    @MainActor public static func run(_ source: String, timeout: Duration = .seconds(10)) async throws -> Output {
        try await WebWorkerRuntime.run(source, timeout: timeout, python: false)
    }
}

/// A single offline computation in WebKit's separate content process.
@MainActor
final class WebWorkerRuntime: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private let python: Bool
    private let webView: WKWebView
    private let script: SkillScript?
    private let source: String
    private let executionTimeout: Duration
    private var continuation: CheckedContinuation<CodeRuntimeOutput, Error>?
    private var pythonStarted = false
    private var watchdog: Task<Void, Never>?

    private init(source: String, timeout: Duration, python: Bool, script: SkillScript?) {
        self.script = script
        self.python = python
        self.source = source
        self.executionTimeout = timeout
        let configuration = WKWebViewConfiguration()
        if python { configuration.setURLSchemeHandler(PythonResources(), forURLScheme: "hlpy") }
        configuration.websiteDataStore = .nonPersistent()
        // A computation view has no on-screen frame. Keep it scheduled for the duration of this run.
        if #available(macOS 14, iOS 17, *) { configuration.preferences.inactiveSchedulingPolicy = .none }
        self.webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
    }

    static func run(_ source: String, timeout: Duration, python: Bool, script: SkillScript? = nil) async throws -> CodeRuntimeOutput {
        let run = WebWorkerRuntime(source: source, timeout: timeout, python: python, script: script)
        return try await run.start()
    }

    private func start() async throws -> CodeRuntimeOutput {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                webView.navigationDelegate = self
                if python { webView.configuration.userContentController.add(self, name: "hlPythonReady") }
                armDeadline(.seconds(20))
                if python {
                    webView.load(URLRequest(url: URL(string: PythonResources.origin + "index.html")!))
                    return
                }
                webView.loadHTMLString("""
                    <!doctype html><meta http-equiv="Content-Security-Policy"
                    content="default-src 'none'; script-src 'unsafe-eval'; worker-src blob:; connect-src 'none'">
                    """, baseURL: nil)
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard continuation != nil else { return }
        armDeadline(python ? .seconds(90) : executionTimeout)
        var payload: [String: Any] = ["source": source]
        if let script {
            payload["script"] = ["path": script.path, "args": script.arguments, "files": script.files.mapValues { $0.base64EncodedString() }] as [String: Any]
        }
        webView.callAsyncJavaScript(Self.driver, arguments: ["payload": payload, "workerCode": python ? PythonResources.worker : Self.worker],
                                    in: nil, in: .page) { [weak self] result in
            switch result {
            case .failure(let error): self?.finish(.failure(error))
            case .success(let value):
                guard let record = value as? [String: Any], let text = record["text"] as? String,
                      let isError = record["isError"] as? Bool else {
                    self?.finish(.failure(URLError(.cannotParseResponse)))
                    return
                }
                let image = (record["png"] as? String).flatMap { $0.utf8.count <= 4_194_304 ? Data(base64Encoded: $0) : nil }
                self?.finish(.success(CodeRuntimeOutput(text: text, isError: isError, imageData: image)))
            }
        }
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(.failure(URLError(.networkConnectionLost)))
    }

    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard python, !pythonStarted, continuation != nil, message.frameInfo.isMainFrame else { return }
        pythonStarted = true
        armDeadline(executionTimeout)
    }

    private func armDeadline(_ timeout: Duration) {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            self?.finish(.failure(URLError(.timedOut)))
        }
    }

    private func finish(_ result: Result<CodeRuntimeOutput, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        watchdog?.cancel()
        watchdog = nil
        webView.evaluateJavaScript("globalThis.activeWorker?.terminate()", in: nil, in: .page, completionHandler: nil)
        if python { webView.configuration.userContentController.removeScriptMessageHandler(forName: "hlPythonReady") }
        webView.navigationDelegate = nil
        webView.stopLoading()
        continuation.resume(with: result)
    }

    private static let driver = """
    const url = URL.createObjectURL(new Blob([workerCode], { type: "text/javascript" }));
    try {
        const worker = new Worker(url);
        globalThis.activeWorker = worker;
        return await new Promise((resolve, reject) => {
            worker.onerror = event => resolve({ text: event.message || "JavaScript error", isError: true });
            worker.onmessage = event => {
                const value = event.data;
                if (value?.ready === true) {
                    globalThis.webkit?.messageHandlers?.hlPythonReady?.postMessage(true);
                    return;
                }
                if (typeof value?.text === "string" && typeof value?.isError === "boolean") {
                    resolve({ text: value.text.slice(0, 65536), isError: value.isError,
                              png: typeof value.png === "string" && value.png.length <= 4194304 ? value.png : null });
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
    onmessage = async ({data: {source, script}}) => {
        const send = postMessage.bind(self);
        let output = "";
        const format = value => {
            if (typeof value === "string") return value;
            try { return JSON.stringify(value) ?? String(value); } catch { return String(value); }
        };
        const write = (...values) => {
            if (output.length < 65536) {
                output = (output + (output ? "\n" : "") + values.map(format).join(" ")).slice(0, 65536);
            }
        };
        self.console = {log: write, info: write, warn: write, error: write, debug: write};
        try {
            if (script) {
                self.argv = Object.freeze([script.path, ...script.args]);
                self.skill = Object.freeze({readText(path) {
                    if (!Object.hasOwn(script.files, path)) throw new Error("Unknown skill file: " + path);
                    return new TextDecoder().decode(Uint8Array.from(atob(script.files[path]), ch => ch.charCodeAt(0)));
                }});
            }
            const result = await (0, eval)(source);
            if (result !== undefined) write(result);
            send({ text: output, isError: false });
        } catch (error) {
            write(String(error));
            send({ text: output, isError: true });
        }
    };
    """#
}
