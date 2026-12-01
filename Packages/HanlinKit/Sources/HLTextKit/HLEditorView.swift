#if canImport(UIKit)
import SwiftUI
import UIKit
import HLTextModel

/// Display mode for `HLEditorView`.
public enum HLEditorMode: String, CaseIterable, Sendable {
    case rich
    case source
}

/// TextKit 2 Markdown editor that keeps the underlying Markdown string as the single source of truth.
public struct HLEditorView: UIViewRepresentable {
    @Binding public var text: String
    public var mode: HLEditorMode
    public var baseFontSize: CGFloat
    public var bottomInset: CGFloat
    public var showsFormattingBar: Bool

    public init(
        text: Binding<String>,
        mode: HLEditorMode = .rich,
        baseFontSize: CGFloat = 16,
        bottomInset: CGFloat = 66,
        showsFormattingBar: Bool = true
    ) {
        self._text = text
        self.mode = mode
        self.baseFontSize = baseFontSize
        self.bottomInset = bottomInset
        self.showsFormattingBar = showsFormattingBar
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    public func makeUIView(context: Context) -> UITextView {
        let textView = UITextView(usingTextLayoutManager: true)
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.allowsEditingTextAttributes = false
        textView.adjustsFontForContentSizeCategory = true
        textView.keyboardDismissMode = .interactive
        textView.writingToolsBehavior = .complete
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 4, bottom: bottomInset, right: 4)
        textView.textContainer.lineFragmentPadding = 4
        textView.accessibilityIdentifier = "HLEditorTextView"

        if showsFormattingBar {
            textView.inputAccessoryView = context.coordinator.makeFormattingToolbar(for: textView)
        }

        context.coordinator.textView = textView
        textView.text = text
        context.coordinator.applyStyling(to: textView, mode: mode, baseFontSize: baseFontSize)
        return textView
    }

    public func updateUIView(_ textView: UITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        coordinator.textView = textView

        let desiredInset = UIEdgeInsets(top: 12, left: 4, bottom: bottomInset, right: 4)
        if textView.textContainerInset != desiredInset {
            textView.textContainerInset = desiredInset
        }

        let modeChanged = coordinator.lastMode != mode
        let fontChanged = coordinator.lastFontSize != baseFontSize

        // Only replace text when the external binding diverged from the view (e.g., AI optimize/OCR/import).
        if textView.text != text && textView.markedTextRange == nil {
            let previousSelection = textView.selectedRange
            coordinator.isSyncingFromBinding = true
            textView.text = text
            coordinator.isSyncingFromBinding = false
            coordinator.applyStyling(to: textView, mode: mode, baseFontSize: baseFontSize)
            let newLength = (text as NSString).length
            if previousSelection.location != NSNotFound {
                let loc = min(previousSelection.location, newLength)
                let len = min(previousSelection.length, newLength - loc)
                textView.selectedRange = NSRange(location: loc, length: len)
            }
            return
        }

        if modeChanged || fontChanged {
            coordinator.applyStyling(to: textView, mode: mode, baseFontSize: baseFontSize)
        }
    }

    @MainActor
    public final class Coordinator: NSObject, UITextViewDelegate {
        var parent: HLEditorView
        weak var textView: UITextView?
        var isSyncingFromBinding = false
        var lastMode: HLEditorMode?
        var lastFontSize: CGFloat?

        init(_ parent: HLEditorView) {
            self.parent = parent
        }

        public func textViewDidChange(_ textView: UITextView) {
            guard !isSyncingFromBinding else { return }
            let updated = textView.text ?? ""
            if parent.text != updated {
                parent.text = updated
            }
            // Never restyle during active IME composition (e.g., Chinese Pinyin marked text).
            if textView.markedTextRange == nil {
                applyStyling(to: textView, mode: parent.mode, baseFontSize: parent.baseFontSize)
            }
        }

        public func textView(
            _ textView: UITextView,
            shouldChangeTextIn range: NSRange,
            replacementText replacement: String
        ) -> Bool {
            guard parent.mode == .rich,
                  replacement == "\n",
                  textView.markedTextRange == nil,
                  let currentText = textView.text,
                  let transformed = MarkdownEditTransform.handleReturn(in: currentText, selection: range) else {
                return true
            }

            applyTransformResult(transformed, to: textView)
            return false
        }

        public func applyAction(_ action: MarkdownEditAction) {
            guard let textView else { return }
            let currentText = textView.text ?? ""
            let result = MarkdownEditTransform.apply(action, to: currentText, selection: textView.selectedRange)
            applyTransformResult(result, to: textView)
        }

        private func applyTransformResult(_ result: MarkdownEditResult, to textView: UITextView) {
            let fullRange = textView.textRange(from: textView.beginningOfDocument, to: textView.endOfDocument)
            if let fullRange {
                textView.replace(fullRange, withText: result.text)
            } else {
                textView.text = result.text
            }
            textView.selectedRange = result.selection
            if parent.text != result.text {
                parent.text = result.text
            }
            applyStyling(to: textView, mode: parent.mode, baseFontSize: parent.baseFontSize)
        }

        func applyStyling(to textView: UITextView, mode: HLEditorMode, baseFontSize: CGFloat) {
            lastMode = mode
            lastFontSize = baseFontSize

            let storage = textView.textStorage
            let source = storage.string
            let fullRange = NSRange(location: 0, length: storage.length)

            let bodyFont: UIFont = mode == .source
                ? .monospacedSystemFont(ofSize: max(13, baseFontSize - 1), weight: .regular)
                : .systemFont(ofSize: baseFontSize, weight: .regular)

            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.lineSpacing = 4

            let baseAttributes: [NSAttributedString.Key: Any] = [
                .font: bodyFont,
                .foregroundColor: UIColor.label,
                .paragraphStyle: paragraphStyle
            ]

            let savedSelection = textView.selectedRange

            storage.beginEditing()
            if fullRange.length > 0 {
                storage.setAttributes(baseAttributes, range: fullRange)
                if mode == .rich {
                    let spans = MarkdownEditorHighlighter.highlight(source)
                    for span in spans where NSMaxRange(span.range) <= fullRange.length {
                        applySpan(span, to: storage, baseFontSize: baseFontSize)
                    }
                }
            }
            storage.endEditing()

            textView.typingAttributes = baseAttributes
            if savedSelection.location != NSNotFound {
                let loc = min(savedSelection.location, storage.length)
                let len = min(savedSelection.length, storage.length - loc)
                let restored = NSRange(location: loc, length: len)
                if textView.selectedRange != restored {
                    textView.selectedRange = restored
                }
            }
        }

        private func applySpan(_ span: MarkdownHighlightSpan, to storage: NSTextStorage, baseFontSize: CGFloat) {
            let range = span.range
            switch span.style {
            case .heading(let level):
                let scale: CGFloat
                switch level {
                case 1: scale = 1.50
                case 2: scale = 1.32
                case 3: scale = 1.18
                case 4: scale = 1.08
                default: scale = 1.02
                }
                let font = UIFont.systemFont(ofSize: round(baseFontSize * scale), weight: .bold)
                storage.addAttribute(.font, value: font, range: range)

            case .syntaxMarker:
                storage.addAttribute(.foregroundColor, value: UIColor.tertiaryLabel, range: range)

            case .bold:
                addFontTrait(.traitBold, in: range, storage: storage, fallbackSize: baseFontSize)

            case .italic:
                addFontTrait(.traitItalic, in: range, storage: storage, fallbackSize: baseFontSize)

            case .strikethrough:
                storage.addAttributes([
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .foregroundColor: UIColor.secondaryLabel
                ], range: range)

            case .inlineCode:
                let mono = UIFont.monospacedSystemFont(ofSize: max(12, baseFontSize - 1), weight: .regular)
                storage.addAttributes([
                    .font: mono,
                    .backgroundColor: UIColor.secondarySystemFill
                ], range: range)

            case .codeFence:
                let mono = UIFont.monospacedSystemFont(ofSize: max(12, baseFontSize - 2), weight: .regular)
                storage.addAttributes([
                    .font: mono,
                    .foregroundColor: UIColor.tertiaryLabel
                ], range: range)

            case .codeBlock:
                let mono = UIFont.monospacedSystemFont(ofSize: max(12, baseFontSize - 1.5), weight: .regular)
                storage.addAttributes([
                    .font: mono,
                    .backgroundColor: UIColor.secondarySystemBackground
                ], range: range)

            case .blockquote:
                storage.addAttribute(.foregroundColor, value: UIColor.secondaryLabel, range: range)

            case .listMarker:
                storage.addAttributes([
                    .foregroundColor: UIColor.tintColor,
                    .font: UIFont.monospacedSystemFont(ofSize: baseFontSize, weight: .semibold)
                ], range: range)

            case .linkText:
                storage.addAttributes([
                    .foregroundColor: UIColor.link,
                    .underlineStyle: NSUnderlineStyle.single.rawValue
                ], range: range)

            case .linkURL:
                storage.addAttribute(.foregroundColor, value: UIColor.tertiaryLabel, range: range)

            case .mathBlock, .inlineMath:
                let mono = UIFont.monospacedSystemFont(ofSize: max(12, baseFontSize - 1), weight: .regular)
                storage.addAttributes([
                    .font: mono,
                    .foregroundColor: UIColor.systemIndigo,
                    .backgroundColor: UIColor.systemIndigo.withAlphaComponent(0.08)
                ], range: range)

            case .thematicBreak:
                storage.addAttribute(.foregroundColor, value: UIColor.separator, range: range)
            }
        }

        private func addFontTrait(
            _ trait: UIFontDescriptor.SymbolicTraits,
            in range: NSRange,
            storage: NSTextStorage,
            fallbackSize: CGFloat
        ) {
            storage.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
                let current = (value as? UIFont) ?? UIFont.systemFont(ofSize: fallbackSize)
                let traits = current.fontDescriptor.symbolicTraits.union(trait)
                if let descriptor = current.fontDescriptor.withSymbolicTraits(traits) {
                    storage.addAttribute(.font, value: UIFont(descriptor: descriptor, size: current.pointSize), range: subrange)
                }
            }
        }

        func makeFormattingToolbar(for textView: UITextView) -> UIToolbar {
            let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
            toolbar.sizeToFit()

            let actions: [(String, String, MarkdownEditAction)] = [
                ("number", "标题", .heading),
                ("bold", "粗体", .bold),
                ("italic", "斜体", .italic),
                ("chevron.left.forwardslash.chevron.right", "行内代码", .inlineCode),
                ("list.bullet", "无序列表", .bulletList),
                ("list.number", "有序列表", .numberedList),
                ("text.quote", "引用", .blockquote),
                ("curlybraces", "代码块", .codeBlock),
                ("function", "公式块", .mathBlock)
            ]

            var items: [UIBarButtonItem] = actions.map { symbol, label, action in
                let button = UIBarButtonItem(
                    image: UIImage(systemName: symbol),
                    primaryAction: UIAction { [weak self] _ in
                        self?.applyAction(action)
                    }
                )
                button.accessibilityLabel = label
                return button
            }

            items.append(.flexibleSpace())
            let done = UIBarButtonItem(
                image: UIImage(systemName: "keyboard.chevron.compact.down"),
                primaryAction: UIAction { [weak textView] _ in
                    textView?.resignFirstResponder()
                }
            )
            done.accessibilityLabel = "收起键盘"
            items.append(done)

            toolbar.items = items
            return toolbar
        }
    }
}
#endif
