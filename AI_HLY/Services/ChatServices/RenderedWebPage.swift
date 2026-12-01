import SwiftUI
import WebKit

/// A foreground browser for one reading request. The user chooses when the rendered page is ready.
@MainActor
final class RenderedWebPage: NSObject, ObservableObject, WKNavigationDelegate {
    struct Result {
        let url: URL
        let title: String
        let content: String
        let icon: String
    }
    let initialURL: URL
    let view: WKWebView
    @Published private(set) var address: URL
    @Published private(set) var ready = false
    @Published private(set) var failure: String?
    @Published private(set) var submission: URL?
    private var pendingSubmission: ((WKNavigationActionPolicy) -> Void)?
    private(set) var result: Result?

    init(url: URL) {
        initialURL = url
        address = url
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        view.navigationDelegate = self
    }

    static func accepts(_ url: URL) -> Bool {
        ["https", "http"].contains(url.scheme?.lowercased()) && url.host != nil && url.user == nil && url.password == nil
    }

    func start() {
        guard Self.accepts(initialURL) else { return }
        view.load(URLRequest(url: initialURL))
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, Self.accepts(url) else { decisionHandler(.cancel); return }
        if action.navigationType == .formSubmitted || action.navigationType == .formResubmitted ||
            !["GET","HEAD"].contains(action.request.httpMethod ?? "GET") {
            resolveSubmission(false)
            pendingSubmission = decisionHandler
            submission = url
        } else { decisionHandler(.allow) }
    }

    func resolveSubmission(_ allow: Bool) {
        let pending = pendingSubmission
        pendingSubmission = nil
        submission = nil
        pending?(allow ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        ready = false
        failure = nil
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        address = webView.url ?? initialURL
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        address = webView.url ?? initialURL
        ready = true
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { failure = error.localizedDescription }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failure = error.localizedDescription
    }

    func capture() async -> Bool {
        do {
            let payload = try await view.callAsyncJavaScript("""
                const candidates = Array.from(document.querySelectorAll('main,article,[role="main"]'));
                const text = candidates.map(e => e.innerText.trim()).filter(Boolean)
                    .sort((a,b) => b.length-a.length)[0] || document.body?.innerText.trim() || '';
                return {url: location.href, title: document.title, content: Array.from(text.slice(0,10000)).slice(0,5000).join(''),
                    icon: document.querySelector('link[rel~="icon"]')?.href || ''};
                """, arguments: [:], in: nil, contentWorld: .defaultClient)
            guard let data = payload as? [String: String], let url = URL(string: data["url"] ?? ""),
                  Self.accepts(url), let content = data["content"], !content.isEmpty else {
                throw NSError(domain: "WebRead", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "当前页面尚无可读取的正文。")])
            }
            let icon = URL(string: data["icon"] ?? "").flatMap { Self.accepts($0) ? $0 : nil }
            result = Result(url: url, title: data["title"].flatMap { $0.isEmpty ? nil : $0 } ?? url.host ?? "",
                            content: content, icon: icon?.absoluteString ?? "")
            return true
        } catch {
            failure = error.localizedDescription
            return false
        }
    }
}

private struct BrowserSurface: UIViewRepresentable {
    let page: RenderedWebPage
    func makeUIView(context: Context) -> WKWebView { page.start(); return page.view }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct RenderedPageSheet: View {
    @ObservedObject var page: RenderedWebPage
    let decide: (Bool) -> Void
    @State private var capturing = false
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text(verbatim: page.address.absoluteString).font(.caption).lineLimit(1).truncationMode(.middle)
                if let failure = page.failure { Text(verbatim: failure).font(.caption).foregroundStyle(.secondary) }
                BrowserSurface(page: page)
            }
            .navigationTitle("网页阅读").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { decide(false) } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("读取当前页") {
                        capturing = true
                        Task {
                            if await page.capture() { decide(true) }
                            capturing = false
                        }
                    }.disabled(!page.ready || capturing)
                }
            }
            .alert("提交网页表单？", isPresented: Binding(get: { page.submission != nil }, set: { _ in })) {
                Button("取消", role: .cancel) { page.resolveSubmission(false) }
                Button("提交") { page.resolveSubmission(true) }
            } message: { Text(verbatim: page.submission?.absoluteString ?? "") }
        }
        .onDisappear { page.resolveSubmission(false); page.view.stopLoading() }
    }
}
