import HLTextKit
import SwiftUI
import UIKit
import XCTest

@MainActor
final class HLEditorViewTests: XCTestCase {
    func testRichAndSourceStylingAndSmartReturn() async throws {
        var markdown = "# 标题\n- 第一项"
        let binding = Binding(get: { markdown }, set: { markdown = $0 })

        let host = UIHostingController(rootView: HLEditorView(text: binding, mode: .rich))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()

        func findTextView(in view: UIView) -> UITextView? {
            if let tv = view as? UITextView { return tv }
            for child in view.subviews {
                if let match = findTextView(in: child) { return match }
            }
            return nil
        }

        let textView = try XCTUnwrap(findTextView(in: host.view))
        XCTAssertNotNil(textView.textLayoutManager, "HLEditorView must use TextKit 2")
        XCTAssertEqual(textView.writingToolsBehavior, .complete)
        XCTAssertNotNil(textView.inputAccessoryView)

        // Rich mode: heading content is larger & bold, marker is dimmed
        let headingFont = try XCTUnwrap(textView.textStorage.attribute(.font, at: 2, effectiveRange: nil) as? UIFont)
        XCTAssertGreaterThan(headingFont.pointSize, 20)
        XCTAssertTrue(headingFont.fontDescriptor.symbolicTraits.contains(.traitBold))

        // Smart Return on unordered list item
        let endLocation = (markdown as NSString).length
        textView.selectedRange = NSRange(location: endLocation, length: 0)
        let shouldInsert = textView.delegate?.textView?(
            textView,
            shouldChangeTextIn: NSRange(location: endLocation, length: 0),
            replacementText: "\n"
        )
        XCTAssertEqual(shouldInsert, false)
        XCTAssertEqual(markdown, "# 标题\n- 第一项\n- ")
        XCTAssertEqual(textView.text, markdown)

        // Switch to source mode: text stays intact and uses monospaced body font
        host.rootView = HLEditorView(text: binding, mode: .source)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        await Task.yield()

        let sourceFont = try XCTUnwrap(textView.textStorage.attribute(.font, at: 2, effectiveRange: nil) as? UIFont)
        XCTAssertLessThanOrEqual(sourceFont.pointSize, 16)
        XCTAssertEqual(textView.text, markdown)
    }
}
