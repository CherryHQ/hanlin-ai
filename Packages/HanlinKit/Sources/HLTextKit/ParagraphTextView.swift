#if canImport(UIKit)
import SwiftUI
import UIKit
import HLTextModel

public struct ParagraphTextView: View {
    public let paragraph: MarkdownParagraph
    public let fontSize: CGFloat
    @State private var loaded: [URL: UIImage] = [:]

    public init(paragraph: MarkdownParagraph, fontSize: CGFloat) {
        self.paragraph = paragraph
        self.fontSize = fontSize
    }

    public var body: some View {
        let urls = paragraph.runs.compactMap { $0.image?.url }
        rendered
            .task(id: urls) {
                let wanted = Set(urls)
                if loaded.keys.contains(where: { !wanted.contains($0) }) {
                    loaded = loaded.filter { wanted.contains($0.key) }
                }
                for url in urls where loaded[url] == nil {
                    if Task.isCancelled { return }
                    if let image = await MarkdownImageLoader.shared.image(at: url), !Task.isCancelled {
                        loaded[url] = image
                    }
                }
            }
    }

    @ViewBuilder private var rendered: some View {
        let view = ParagraphStorageView(paragraph: paragraph, fontSize: fontSize, loaded: loaded)
        if paragraph.runs.count == 1, let run = paragraph.runs.first, let image = run.image,
           !image.alt.isEmpty, loaded[image.url] != nil {
            view.accessibilityRepresentation {
                if let link = run.link {
                    Link(destination: link) { Text(verbatim: image.alt) }
                } else {
                    Text(verbatim: image.alt).accessibilityAddTraits(.isImage)
                }
            }
        } else {
            view
        }
    }

}

private final class ParagraphImageAttachment: NSTextAttachment {
    override func attachmentBounds(for attributes: [NSAttributedString.Key: Any], location: any NSTextLocation,
                                   textContainer: NSTextContainer?, proposedLineFragment: CGRect, position: CGPoint) -> CGRect {
        guard let image, image.size.width > 0 else { return .zero }
        let width = min(image.size.width, proposedLineFragment.width)
        return CGRect(x: 0, y: 0, width: width, height: image.size.height * width / image.size.width)
    }
}

private struct ParagraphStorageView: UIViewRepresentable {
    let paragraph: MarkdownParagraph
    let fontSize: CGFloat
    let loaded: [URL: UIImage]
    @Environment(\.openURL) private var openURL

    final class Coordinator: NSObject, UITextViewDelegate {
        fileprivate var paragraph: MarkdownParagraph?
        fileprivate var loaded: [URL: UIImage] = [:]
        fileprivate var size: CGFloat?
        fileprivate var openURL: OpenURLAction?

        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content else { return defaultAction }
            return UIAction { [weak self] _ in self?.openURL?(url) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView(usingTextLayoutManager: true)
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let state = context.coordinator
        state.openURL = openURL
        guard state.paragraph != paragraph || state.size != fontSize || state.loaded != loaded else { return }
        let formatted = NSMutableAttributedString(string: "")
        for run in paragraph.runs {
            let code = run.intent.contains(.code)
            let weight: UIFont.Weight = run.intent.contains(.stronglyEmphasized) ? .bold : .regular
            var font: UIFont = code ? .monospacedSystemFont(ofSize: fontSize, weight: weight) : .systemFont(ofSize: fontSize, weight: weight)
            if run.intent.contains(.emphasized),
               let italic = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic)) {
                font = UIFont(descriptor: italic, size: fontSize)
            }
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.label]
            if let link = run.link { attributes[.link] = link }
            if code { attributes[.backgroundColor] = UIColor.secondarySystemBackground }
            if run.intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let reference = run.image, let image = loaded[reference.url] {
                let attachment = ParagraphImageAttachment()
                attachment.image = image
                attachment.accessibilityLabel = reference.alt
                let item = NSMutableAttributedString(attachment: attachment)
                item.addAttributes(attributes, range: NSRange(location: 0, length: item.length))
                formatted.append(item)
            } else {
                formatted.append(NSAttributedString(string: run.text, attributes: attributes))
            }
        }
        let selection = view.selectedRange
        view.textStorage.setAttributedString(formatted)
        if selection.location != NSNotFound {
            let location = min(selection.location, formatted.length)
            view.selectedRange = NSRange(location: location, length: min(selection.length, formatted.length - location))
        }
        state.loaded = loaded
        state.paragraph = paragraph
        state.size = fontSize
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(size.height))
    }
}
#endif
