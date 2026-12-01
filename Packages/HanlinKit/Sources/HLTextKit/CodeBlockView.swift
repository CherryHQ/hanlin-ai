#if canImport(UIKit)
import SwiftUI
import UIKit
import HLTextModel

/// Read-only TextKit 2 layout with native selection and soft wrapping at the available width.
public struct CodeBlockView: UIViewRepresentable {
    public let code: FencedCode
    public let fontSize: CGFloat

    public init(code: FencedCode, fontSize: CGFloat) {
        self.code = code
        self.fontSize = fontSize
    }

    public func makeUIView(context: Context) -> UITextView {
        let view = UITextView(usingTextLayoutManager: true)
        view.isEditable = false
        view.isScrollEnabled = false
        view.textContainerInset = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        view.textContainer.lineFragmentPadding = 0
        view.backgroundColor = .secondarySystemBackground
        view.textColor = .label
        view.layer.cornerRadius = 8
        return view
    }

    public final class Coordinator {
        fileprivate var buffer = CodeHighlightBuffer()
        fileprivate var source = ""
        fileprivate var language: String?
        fileprivate var size: CGFloat?
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func updateUIView(_ view: UITextView, context: Context) {
        let state = context.coordinator
        let sameText = state.source.utf8.elementsEqual(code.text.utf8)
        guard !sameText || state.size != fontSize || state.language != code.language else { return }
        if state.size != fontSize { state.buffer = CodeHighlightBuffer() }
        let patch = state.buffer.update(code.text, language: code.language)
        let storage = view.textStorage
        let selection = view.selectedRange
        storage.beginEditing()
        if !sameText {
            if code.text.utf8.starts(with: state.source.utf8) {
                let suffix = String(decoding: code.text.utf8.dropFirst(state.source.utf8.count), as: UTF8.self)
                storage.replaceCharacters(in: NSRange(location: storage.length, length: 0), with: suffix)
            } else {
                storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: code.text)
            }
        }
        storage.setAttributes([.font: UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
                               .foregroundColor: UIColor.label], range: patch.range)
        for token in patch.tokens {
            let color: UIColor = switch token.kind {
            case .keyword: CodePalette.keyword
            case .number: CodePalette.number
            case .comment: .secondaryLabel
            case .string: CodePalette.string
            }
            storage.addAttribute(.foregroundColor, value: color, range: token.range)
        }
        storage.endEditing()
        if selection.location != NSNotFound {
            let location = min(selection.location, storage.length)
            view.selectedRange = NSRange(location: location, length: min(selection.length, storage.length - location))
        }
        state.source = code.text
        state.size = fontSize
        state.language = code.language
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
    }
}
private enum CodePalette {
    static let keyword = adaptive(light: 0x663399, dark: 0xD7A8FF)
    static let number = adaptive(light: 0x17568A, dark: 0x91CBFF)
    static let string = adaptive(light: 0x14614E, dark: 0x92D8BD)

    private static func adaptive(light: UInt32, dark: UInt32) -> UIColor {
        UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
    }
}
#endif
