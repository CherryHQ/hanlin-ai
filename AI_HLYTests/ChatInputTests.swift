import SwiftUI
import XCTest
@testable import AI_Hanlin

@MainActor
final class ChatInputTests: XCTestCase {
    func testReturnUsesUpdatedRunCallback() async throws {
        var deliveries: [String] = []
        func input(_ run: String) -> InputTextField {
            InputTextField(text: .constant("instruction"), onSendMessage: { deliveries.append(run) })
        }
        let host = UIHostingController(rootView: input("previous"))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 100))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()

        func field(in view: UIView) -> UITextField? {
            if let textField = view as? UITextField { return textField }
            for child in view.subviews {
                if let match = field(in: child) { return match }
            }
            return nil
        }
        let original = try XCTUnwrap(field(in: host.view))
        host.rootView = input("current")
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        await Task.yield()
        let updated = try XCTUnwrap(field(in: host.view))
        XCTAssertTrue(original === updated)
        XCTAssertEqual(updated.delegate?.textFieldShouldReturn?(updated), true)
        XCTAssertEqual(deliveries, ["current"])
    }
}
