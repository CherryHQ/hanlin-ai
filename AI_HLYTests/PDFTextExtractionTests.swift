import PDFKit
import UIKit
import XCTest
@testable import AI_Hanlin

@MainActor
final class PDFTextExtractionTests: XCTestCase {
    func testScannedPageBetweenTwoNativePagesIsRecognizedInOrder() async throws {
        let rect = CGRect(x: 0, y: 0, width: 600, height: 300)
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 30), .foregroundColor: UIColor.black]
        let scan = UIGraphicsImageRenderer(bounds: rect).image { drawing in
            UIColor.white.setFill()
            drawing.fill(rect)
            ("MEETING AGENDA" as NSString).draw(at: CGPoint(x: 40, y: 70), withAttributes: attributes)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try UIGraphicsPDFRenderer(bounds: rect).writePDF(to: url) { pdf in
            pdf.beginPage()
            ("Opening" as NSString).draw(at: .zero, withAttributes: attributes)
            pdf.beginPage()
            scan.draw(in: rect)
            pdf.beginPage()
            ("Closing" as NSString).draw(at: .zero, withAttributes: attributes)
        }
        let document = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertTrue((document.page(at: 1)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        let text = try await extractContent(from: url)
        let opening = try XCTUnwrap(text.range(of: "Opening"))
        let scanned = try XCTUnwrap(text.range(of: "MEETING AGENDA", options: .caseInsensitive))
        let closing = try XCTUnwrap(text.range(of: "Closing"))
        XCTAssertLessThan(opening.upperBound, scanned.lowerBound)
        XCTAssertLessThan(scanned.upperBound, closing.lowerBound)
    }
}
