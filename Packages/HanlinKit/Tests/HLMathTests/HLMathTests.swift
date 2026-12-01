import CoreGraphics
import Foundation
import Testing
@testable import HLMath

@Test func mathParserHandlesFractionsRootsScriptsMatricesAndSymbols() throws {
    let quadratic = try MathParser.parse(#"$$x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}$$"#)
    guard case .row(let nodes) = quadratic else { Issue.record("Expected row"); return }
    #expect(nodes.count == 3)
    guard case .fraction = nodes[2] else { Issue.record("Expected fraction"); return }

    let sum = try MathParser.parse(#"\sum_{i=1}^{n} \alpha_i"#)
    guard case .row(let sumNodes) = sum,
          case .largeOp(let op, let sub, let sup) = sumNodes.first else {
        Issue.record("Expected largeOp")
        return
    }
    #expect(op == "∑")
    #expect(sub != nil && sup != nil)

    let matrix = try MathParser.parse(#"\begin{pmatrix} 1 & 2 \\ 3 & 4 \end{pmatrix}"#)
    guard case .matrix(let kind, let rows) = matrix else {
        Issue.record("Expected matrix")
        return
    }
    #expect(kind == .paren)
    #expect(rows.count == 2)
    #expect(rows[0].count == 2)
    #expect(rows[1].count == 2)
}

@Test func mathRendererComputesMetricsAndDrawsIntoBitmapContext() throws {
    let expressions = [
        #"$E = mc^2$"#,
        #"$$\int_0^\infty e^{-x^2}\,dx = \frac{\sqrt{\pi}}{2}$$"#,
        #"$$\begin{cases} x^2 & x \ge 0 \\ -x & x < 0 \end{cases}$$"#,
        #"$$\hat{y} + \vec{v} + \overline{AB} + \sqrt[3]{27}$$"#
    ]

    for tex in expressions {
        let display = MathRenderer.layout(tex, fontSize: 18)
        #expect(display.width > 10)
        #expect(display.height > 10)

        let w = max(1, Int(ceil(display.width)))
        let h = max(1, Int(ceil(display.height)))
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: &pixels,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        // Flip to top-left origin matching SwiftUI Canvas / UIKit
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        display.drawTopLeft(in: ctx, at: .zero)

        let drawnPixels = pixels.enumerated().filter { $0.offset % 4 == 3 && $0.element > 0 }.count
        #expect(drawnPixels > 0, "Expected visible ink for \(tex)")
    }

    // Display-mode sum stacks limits vertically so it is taller than inline-mode sum.
    let inlineSum = MathRenderer.layout(#"\sum_{i=1}^{n} i"#, fontSize: 18, displayMode: false)
    let displaySum = MathRenderer.layout(#"\sum_{i=1}^{n} i"#, fontSize: 18, displayMode: true)
    #expect(displaySum.height > inlineSum.height)
}
