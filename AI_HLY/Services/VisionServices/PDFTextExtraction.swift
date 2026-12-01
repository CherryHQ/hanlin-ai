import CoreGraphics
import Foundation
import PDFKit
import Vision

enum PDFTextExtraction {
    static func text(from url: URL) async throws -> String {
        guard let document = PDFDocument(url: url), !document.isLocked else { throw CocoaError(.fileReadCorruptFile) }
        var pages: [String] = []
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { throw CocoaError(.fileReadCorruptFile) }
            if let native = page.string, !native.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                pages.append(native)
            } else {
                guard let reference = page.pageRef else { throw CocoaError(.fileReadCorruptFile) }
                let image = try rasterize(reference)
                pages.append(try await recognize(image))
            }
        }
        let result = pages.joined(separator: "\n\n")
        guard !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(domain: "PDFTextExtraction", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "PDF 中没有可读取的文字。")])
        }
        return result
    }

    private static func rasterize(_ page: CGPDFPage) throws -> CGImage {
        let box = page.getBoxRect(.cropBox).standardized
        let rotated = page.rotationAngle % 180 != 0
        let width = rotated ? box.height : box.width
        let height = rotated ? box.width : box.height
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let scale = min(3, 2800 / max(width, height))
        let w = max(1, Int(ceil(width * scale))), h = max(1, Int(ceil(height * scale)))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw CocoaError(.fileReadTooLarge) }
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: bounds, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }

    private static func recognize(_ image: CGImage) async throws -> String {
        if #available(iOS 26, *) {
            var request = RecognizeDocumentsRequest()
            request.textRecognitionOptions.automaticallyDetectLanguage = true
            request.barcodeDetectionOptions.enabled = false
            do {
                let observations = try await request.perform(on: image)
                let text = observations.map { $0.document.text.transcript }.joined(separator: "\n\n")
                if !text.isEmpty { return text }
            } catch {
                try Task.checkCancellation()
            }
        }
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        let lines = try await request.perform(on: image)
        return lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}
