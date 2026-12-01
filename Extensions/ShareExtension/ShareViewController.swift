import HLFoundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@objc(ShareViewController)
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let rootView = ShareComposerView(
            loadContent: { [weak self] in await self?.extractSharedContent() ?? (nil, nil) },
            onSubmit: { [weak self] prompt, text, url in
                self?.submitTask(prompt: prompt, text: text, url: url)
            },
            onCancel: { [weak self] in
                self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
            }
        )
        let hosting = UIHostingController(rootView: rootView)
        addChild(hosting)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        hosting.didMove(toParent: self)
    }

    private func extractSharedContent() async -> (String?, URL?) {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else { return (nil, nil) }
        var extractedText: String?
        var extractedURL: URL?

        for item in items {
            if let attrText = item.attributedContentText?.string.trimmingCharacters(in: .whitespacesAndNewlines),
               !attrText.isEmpty, extractedText == nil {
                extractedText = attrText
            }
            for provider in item.attachments ?? [] {
                if extractedURL == nil, provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let url = try? await loadURL(from: provider) {
                        extractedURL = url
                    }
                }
                if extractedText == nil, provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    if let text = try? await loadText(from: provider) {
                        extractedText = text
                    }
                }
            }
        }
        return (extractedText, extractedURL)
    }

    private func loadURL(from provider: NSItemProvider) async throws -> URL? {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.url.identifier) { item, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else if let nsurl = item as? NSURL {
                    continuation.resume(returning: nsurl as URL)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func loadText(from provider: NSItemProvider) async throws -> String? {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) { item, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let text = item as? String {
                    continuation.resume(returning: text)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func submitTask(prompt: String, text: String?, url: URL?) {
        let task = PendingShareTask(
            prompt: prompt,
            sharedText: text,
            sharedURL: url,
            origin: .shareExtension
        )
        try? PendingShareTaskStore.shared().enqueue(task)
        let deepLink = PendingShareTaskStore.deepLinkURL(for: task.id)
        openHostApp(url: deepLink)
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func openHostApp(url: URL) {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url, options: [:], completionHandler: nil)
                return
            }
            responder = current.next
        }
    }
}

private struct ShareComposerView: View {
    let loadContent: () async -> (String?, URL?)
    let onSubmit: (String, String?, URL?) -> Void
    let onCancel: () -> Void

    @State private var prompt = ""
    @State private var sharedText: String?
    @State private var sharedURL: URL?
    @State private var loading = true

    var body: some View {
        NavigationStack {
            Form {
                Section("交给翰林处理") {
                    TextField("补充说明（可选，例如：总结要点）", text: $prompt, axis: .vertical)
                        .lineLimit(3...6)
                }
                if loading {
                    ProgressView("正在读取分享内容…")
                } else {
                    if let sharedURL {
                        Section("链接") {
                            Text(verbatim: sharedURL.absoluteString)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let sharedText, !sharedText.isEmpty {
                        Section("文本内容") {
                            Text(verbatim: String(sharedText.prefix(600)))
                                .font(.footnote)
                        }
                    }
                }
            }
            .navigationTitle("发送到翰林院")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("发送") {
                        onSubmit(prompt, sharedText, sharedURL)
                    }
                    .disabled(loading)
                }
            }
            .task {
                let (text, url) = await loadContent()
                sharedText = text
                sharedURL = url
                loading = false
            }
        }
    }
}
