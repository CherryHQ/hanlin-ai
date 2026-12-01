import CoreGraphics
import CoreText
import Foundation

/// A laid-out mathematical expression with exact metrics and CoreGraphics drawing.
public final class MathDisplay: @unchecked Sendable {
    public let width: CGFloat
    public let ascent: CGFloat
    public let descent: CGFloat
    public var height: CGFloat { ascent + descent }

    private let drawBlock: (CGContext, CGPoint) -> Void

    init(width: CGFloat, ascent: CGFloat, descent: CGFloat, draw: @escaping (CGContext, CGPoint) -> Void) {
        self.width = max(0, width)
        self.ascent = max(0, ascent)
        self.descent = max(0, descent)
        self.drawBlock = draw
    }

    /// Draws the formula into `context` in a standard flipped (top-left origin) coordinate system
    /// where `baselineOrigin` is `(leftX, baselineY)`.
    public func draw(in context: CGContext, at baselineOrigin: CGPoint) {
        drawBlock(context, baselineOrigin)
    }

    /// Convenience: draws inside a top-left rect starting at `(origin.x, origin.y)`.
    public func drawTopLeft(in context: CGContext, at origin: CGPoint = .zero) {
        draw(in: context, at: CGPoint(x: origin.x, y: origin.y + ascent))
    }
}

/// CoreText-based mathematical typesetting engine implementing TeX-style box layout.
public enum MathRenderer {
    public static func layout(
        _ tex: String,
        fontSize: CGFloat = 17,
        displayMode: Bool? = nil,
        textColor: CGColor = CGColor(gray: 0.1, alpha: 1)
    ) -> MathDisplay {
        let (stripped, detectedDisplay) = MathParser.stripDelimiters(tex)
        let isDisplay = displayMode ?? detectedDisplay
        let node: MathNode
        do {
            node = try MathParser.parse(stripped)
        } catch {
            node = .text(stripped, style: .monospace)
        }
        return layoutNode(node, fontSize: fontSize, isDisplay: isDisplay, color: textColor)
    }

    private static func layoutNode(
        _ node: MathNode,
        fontSize: CGFloat,
        isDisplay: Bool,
        color: CGColor
    ) -> MathDisplay {
        switch node {
        case .row(let children):
            return layoutRow(children, fontSize: fontSize, isDisplay: isDisplay, color: color)

        case .symbol(let glyph, let kind):
            let italic = (kind == .variable && glyph.count == 1 && glyph.first?.isASCII == true)
            let font = makeFont(size: fontSize, italic: italic, bold: false, monospace: false)
            let pad: CGFloat
            switch kind {
            case .binaryOp: pad = fontSize * 0.18
            case .relation: pad = fontSize * 0.24
            case .punctuation: pad = fontSize * 0.06
            default: pad = 0
            }
            return layoutText(glyph, font: font, color: color, leadingPad: pad, trailingPad: kind == .punctuation ? fontSize * 0.14 : pad)

        case .text(let string, let style):
            let font = makeFont(
                size: fontSize,
                italic: style == .italic || style == .calligraphic,
                bold: style == .bold,
                monospace: style == .monospace
            )
            return layoutText(string, font: font, color: color)

        case .space(let em):
            return MathDisplay(width: max(0, em * fontSize), ascent: 0, descent: 0) { _, _ in }

        case .fraction(let numerator, let denominator):
            let childSize = isDisplay ? fontSize * 0.92 : fontSize * 0.76
            let numBox = layoutNode(numerator, fontSize: childSize, isDisplay: false, color: color)
            let denBox = layoutNode(denominator, fontSize: childSize, isDisplay: false, color: color)
            let ruleThickness = max(0.8, fontSize * 0.055)
            let gap = fontSize * 0.14
            let axisHeight = fontSize * 0.28
            let padX = fontSize * 0.12
            let contentWidth = max(numBox.width, denBox.width)
            let totalWidth = contentWidth + padX * 2
            let ascent = axisHeight + ruleThickness / 2 + gap + numBox.height
            let descent = max(0, denBox.height + gap + ruleThickness / 2 - axisHeight)

            return MathDisplay(width: totalWidth, ascent: ascent, descent: descent) { ctx, origin in
                let ruleY = origin.y - axisHeight
                let numX = origin.x + (totalWidth - numBox.width) / 2
                let numBaseY = ruleY - ruleThickness / 2 - gap - numBox.descent
                numBox.draw(in: ctx, at: CGPoint(x: numX, y: numBaseY))

                ctx.saveGState()
                ctx.setFillColor(color)
                ctx.fill(CGRect(x: origin.x + padX * 0.5, y: ruleY - ruleThickness / 2, width: totalWidth - padX, height: ruleThickness))
                ctx.restoreGState()

                let denX = origin.x + (totalWidth - denBox.width) / 2
                let denBaseY = ruleY + ruleThickness / 2 + gap + denBox.ascent
                denBox.draw(in: ctx, at: CGPoint(x: denX, y: denBaseY))
            }

        case .sqrt(let indexNode, let radicand):
            let body = layoutNode(radicand, fontSize: fontSize, isDisplay: isDisplay, color: color)
            let indexBox = indexNode.map { layoutNode($0, fontSize: fontSize * 0.58, isDisplay: false, color: color) }
            let ruleThickness = max(0.8, fontSize * 0.055)
            let topGap = fontSize * 0.14
            let hookWidth = fontSize * 0.52
            let indexWidth = indexBox.map { max(0, $0.width - hookWidth * 0.35) } ?? 0
            let totalWidth = indexWidth + hookWidth + body.width + fontSize * 0.1
            let ascent = max(body.ascent + topGap + ruleThickness, (indexBox?.height ?? 0) * 0.85)
            let descent = body.descent + fontSize * 0.06

            return MathDisplay(width: totalWidth, ascent: ascent, descent: descent) { ctx, origin in
                let topY = origin.y - body.ascent - topGap
                let bottomY = origin.y + body.descent
                let startX = origin.x + indexWidth

                if let indexBox {
                    let ix = origin.x
                    let iy = origin.y - body.ascent * 0.45
                    indexBox.draw(in: ctx, at: CGPoint(x: ix, y: iy))
                }

                ctx.saveGState()
                ctx.setStrokeColor(color)
                ctx.setLineWidth(ruleThickness)
                ctx.setLineJoin(.miter)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: startX, y: origin.y - body.ascent * 0.25))
                ctx.addLine(to: CGPoint(x: startX + hookWidth * 0.22, y: origin.y - body.ascent * 0.35))
                ctx.addLine(to: CGPoint(x: startX + hookWidth * 0.55, y: bottomY))
                ctx.addLine(to: CGPoint(x: startX + hookWidth, y: topY))
                ctx.addLine(to: CGPoint(x: startX + hookWidth + body.width + fontSize * 0.06, y: topY))
                ctx.strokePath()
                ctx.restoreGState()

                body.draw(in: ctx, at: CGPoint(x: startX + hookWidth, y: origin.y))
            }

        case .scripts(let base, let sub, let sup):
            let baseBox = layoutNode(base, fontSize: fontSize, isDisplay: isDisplay, color: color)
            let scriptSize = max(9, fontSize * 0.68)
            let subBox = sub.map { layoutNode($0, fontSize: scriptSize, isDisplay: false, color: color) }
            let supBox = sup.map { layoutNode($0, fontSize: scriptSize, isDisplay: false, color: color) }

            let supShift = max(baseBox.ascent * 0.48, fontSize * 0.38)
            let subShift = max(baseBox.descent + fontSize * 0.18, fontSize * 0.26)
            let scriptWidth = max(subBox?.width ?? 0, supBox?.width ?? 0)
            let gap = fontSize * 0.04
            let totalWidth = baseBox.width + (scriptWidth > 0 ? gap + scriptWidth : 0)
            let ascent = max(baseBox.ascent, supBox.map { supShift + $0.ascent } ?? 0)
            let descent = max(baseBox.descent, subBox.map { subShift + $0.descent } ?? 0)

            return MathDisplay(width: totalWidth, ascent: ascent, descent: descent) { ctx, origin in
                baseBox.draw(in: ctx, at: origin)
                let sx = origin.x + baseBox.width + gap
                if let supBox {
                    supBox.draw(in: ctx, at: CGPoint(x: sx, y: origin.y - supShift))
                }
                if let subBox {
                    subBox.draw(in: ctx, at: CGPoint(x: sx, y: origin.y + subShift))
                }
            }

        case .largeOp(let symbol, let sub, let sup):
            let opFontSize = isDisplay && symbol.count == 1 ? fontSize * 1.45 : fontSize * 1.05
            let opFont = makeFont(size: opFontSize, italic: false, bold: false, monospace: false)
            let opBox = layoutText(symbol, font: opFont, color: color, leadingPad: fontSize * 0.08, trailingPad: fontSize * 0.12)
            let limitSize = max(9, fontSize * 0.65)
            let subBox = sub.map { layoutNode($0, fontSize: limitSize, isDisplay: false, color: color) }
            let supBox = sup.map { layoutNode($0, fontSize: limitSize, isDisplay: false, color: color) }

            if isDisplay {
                let gap = fontSize * 0.08
                let totalWidth = max(opBox.width, subBox?.width ?? 0, supBox?.width ?? 0) + fontSize * 0.12
                let ascent = opBox.ascent + (supBox.map { gap + $0.height } ?? 0)
                let descent = opBox.descent + (subBox.map { gap + $0.height } ?? 0)
                return MathDisplay(width: totalWidth, ascent: ascent, descent: descent) { ctx, origin in
                    opBox.draw(in: ctx, at: CGPoint(x: origin.x + (totalWidth - opBox.width) / 2, y: origin.y))
                    if let supBox {
                        let y = origin.y - opBox.ascent - gap - supBox.descent
                        supBox.draw(in: ctx, at: CGPoint(x: origin.x + (totalWidth - supBox.width) / 2, y: y))
                    }
                    if let subBox {
                        let y = origin.y + opBox.descent + gap + subBox.ascent
                        subBox.draw(in: ctx, at: CGPoint(x: origin.x + (totalWidth - subBox.width) / 2, y: y))
                    }
                }
            } else {
                let scriptWidth = max(subBox?.width ?? 0, supBox?.width ?? 0)
                let supShift = fontSize * 0.42
                let subShift = fontSize * 0.30
                let totalWidth = opBox.width + scriptWidth + fontSize * 0.08
                let ascent = max(opBox.ascent, supBox.map { supShift + $0.ascent } ?? 0)
                let descent = max(opBox.descent, subBox.map { subShift + $0.descent } ?? 0)
                return MathDisplay(width: totalWidth, ascent: ascent, descent: descent) { ctx, origin in
                    opBox.draw(in: ctx, at: origin)
                    let sx = origin.x + opBox.width
                    if let supBox { supBox.draw(in: ctx, at: CGPoint(x: sx, y: origin.y - supShift)) }
                    if let subBox { subBox.draw(in: ctx, at: CGPoint(x: sx, y: origin.y + subShift)) }
                }
            }

        case .delimited(let left, let body, let right):
            let bodyBox = layoutNode(body, fontSize: fontSize, isDisplay: isDisplay, color: color)
            let targetHeight = max(fontSize * 1.1, bodyBox.height)
            let delimSize = min(fontSize * 2.2, max(fontSize, targetHeight * 0.88))
            let delimFont = makeFont(size: delimSize, italic: false, bold: false, monospace: false)
            let leftBox = left.isEmpty ? nil : layoutText(left, font: delimFont, color: color, trailingPad: fontSize * 0.06)
            let rightBox = right.isEmpty ? nil : layoutText(right, font: delimFont, color: color, leadingPad: fontSize * 0.06)
            let totalWidth = (leftBox?.width ?? 0) + bodyBox.width + (rightBox?.width ?? 0)
            let ascent = max(bodyBox.ascent, leftBox?.ascent ?? 0, rightBox?.ascent ?? 0)
            let descent = max(bodyBox.descent, leftBox?.descent ?? 0, rightBox?.descent ?? 0)

            return MathDisplay(width: totalWidth, ascent: ascent, descent: descent) { ctx, origin in
                var x = origin.x
                let centerShift = (bodyBox.ascent - bodyBox.descent) / 2
                if let leftBox {
                    let dy = centerShift - (leftBox.ascent - leftBox.descent) / 2
                    leftBox.draw(in: ctx, at: CGPoint(x: x, y: origin.y - dy))
                    x += leftBox.width
                }
                bodyBox.draw(in: ctx, at: CGPoint(x: x, y: origin.y))
                x += bodyBox.width
                if let rightBox {
                    let dy = centerShift - (rightBox.ascent - rightBox.descent) / 2
                    rightBox.draw(in: ctx, at: CGPoint(x: x, y: origin.y - dy))
                }
            }

        case .matrix(let kind, let rows):
            return layoutMatrix(kind: kind, rows: rows, fontSize: fontSize, color: color)

        case .accent(let kind, let body):
            let bodyBox = layoutNode(body, fontSize: fontSize, isDisplay: isDisplay, color: color)
            let ruleThickness = max(0.8, fontSize * 0.055)
            let gap = fontSize * 0.10
            switch kind {
            case .overline, .bar:
                return MathDisplay(width: bodyBox.width, ascent: bodyBox.ascent + gap + ruleThickness, descent: bodyBox.descent) { ctx, origin in
                    bodyBox.draw(in: ctx, at: origin)
                    ctx.saveGState()
                    ctx.setFillColor(color)
                    ctx.fill(CGRect(x: origin.x, y: origin.y - bodyBox.ascent - gap, width: bodyBox.width, height: ruleThickness))
                    ctx.restoreGState()
                }
            case .underline:
                return MathDisplay(width: bodyBox.width, ascent: bodyBox.ascent, descent: bodyBox.descent + gap + ruleThickness) { ctx, origin in
                    bodyBox.draw(in: ctx, at: origin)
                    ctx.saveGState()
                    ctx.setFillColor(color)
                    ctx.fill(CGRect(x: origin.x, y: origin.y + bodyBox.descent + gap, width: bodyBox.width, height: ruleThickness))
                    ctx.restoreGState()
                }
            case .hat, .vec, .tilde, .dot, .ddot, .overbrace, .underbrace:
                let glyph: String
                switch kind {
                case .hat: glyph = "^"
                case .vec: glyph = "→"
                case .tilde: glyph = "~"
                case .dot: glyph = "·"
                case .ddot: glyph = "··"
                case .overbrace: glyph = "⏞"
                case .underbrace: glyph = "⏟"
                default: glyph = ""
                }
                let markFont = makeFont(size: fontSize * 0.72, italic: false, bold: false, monospace: false)
                let markBox = layoutText(glyph, font: markFont, color: color)
                let totalWidth = max(bodyBox.width, markBox.width)
                if kind == .underbrace {
                    return MathDisplay(width: totalWidth, ascent: bodyBox.ascent, descent: bodyBox.descent + markBox.height * 0.75) { ctx, origin in
                        bodyBox.draw(in: ctx, at: CGPoint(x: origin.x + (totalWidth - bodyBox.width) / 2, y: origin.y))
                        markBox.draw(in: ctx, at: CGPoint(x: origin.x + (totalWidth - markBox.width) / 2, y: origin.y + bodyBox.descent + markBox.ascent * 0.75))
                    }
                }
                return MathDisplay(width: totalWidth, ascent: bodyBox.ascent + markBox.height * 0.65, descent: bodyBox.descent) { ctx, origin in
                    bodyBox.draw(in: ctx, at: CGPoint(x: origin.x + (totalWidth - bodyBox.width) / 2, y: origin.y))
                    markBox.draw(in: ctx, at: CGPoint(x: origin.x + (totalWidth - markBox.width) / 2, y: origin.y - bodyBox.ascent - markBox.descent * 0.35))
                }
            }
        }
    }

    private static func layoutRow(_ nodes: [MathNode], fontSize: CGFloat, isDisplay: Bool, color: CGColor) -> MathDisplay {
        let boxes = nodes.map { layoutNode($0, fontSize: fontSize, isDisplay: isDisplay, color: color) }
        let width = boxes.reduce(0) { $0 + $1.width }
        let ascent = boxes.map(\.ascent).max() ?? fontSize * 0.8
        let descent = boxes.map(\.descent).max() ?? fontSize * 0.2
        return MathDisplay(width: width, ascent: ascent, descent: descent) { ctx, origin in
            var x = origin.x
            for box in boxes {
                box.draw(in: ctx, at: CGPoint(x: x, y: origin.y))
                x += box.width
            }
        }
    }

    private static func layoutMatrix(
        kind: MathNode.MatrixKind,
        rows: [[MathNode]],
        fontSize: CGFloat,
        color: CGColor
    ) -> MathDisplay {
        let cellSize = fontSize * 0.92
        let laidOutRows = rows.map { row in
            row.map { layoutNode($0, fontSize: cellSize, isDisplay: false, color: color) }
        }
        let colCount = laidOutRows.map(\.count).max() ?? 0
        var colWidths = [CGFloat](repeating: 0, count: colCount)
        for row in laidOutRows {
            for (c, box) in row.enumerated() {
                colWidths[c] = max(colWidths[c], box.width)
            }
        }
        let rowSpacing = fontSize * 0.35
        let colSpacing = fontSize * 0.65
        let rowMetrics: [(ascent: CGFloat, descent: CGFloat)] = laidOutRows.map { row in
            (max(fontSize * 0.7, row.map(\.ascent).max() ?? 0), max(fontSize * 0.2, row.map(\.descent).max() ?? 0))
        }
        let gridWidth = colWidths.reduce(0, +) + CGFloat(max(0, colCount - 1)) * colSpacing
        let gridHeight = rowMetrics.reduce(0) { $0 + $1.ascent + $1.descent } + CGFloat(max(0, laidOutRows.count - 1)) * rowSpacing

        let axisHeight = fontSize * 0.28
        let gridAscent = gridHeight / 2 + axisHeight
        let gridDescent = max(0, gridHeight / 2 - axisHeight)

        let gridBox = MathDisplay(width: gridWidth, ascent: gridAscent, descent: gridDescent) { ctx, origin in
            var topY = origin.y - gridAscent
            for (r, row) in laidOutRows.enumerated() {
                let metric = rowMetrics[r]
                let baselineY = topY + metric.ascent
                var x = origin.x
                for (c, box) in row.enumerated() {
                    let cellX = kind == .cases || kind == .aligned
                        ? x
                        : x + (colWidths[c] - box.width) / 2
                    box.draw(in: ctx, at: CGPoint(x: cellX, y: baselineY))
                    x += colWidths[c] + colSpacing
                }
                topY += metric.ascent + metric.descent + rowSpacing
            }
        }

        let (left, right): (String, String)
        switch kind {
        case .paren: (left, right) = ("(", ")")
        case .bracket: (left, right) = ("[", "]")
        case .brace: (left, right) = ("{", "}")
        case .pipe: (left, right) = ("|", "|")
        case .doublePipe: (left, right) = ("‖", "‖")
        case .cases: (left, right) = ("{", "")
        case .plain, .aligned: return gridBox
        }

        let delimFont = makeFont(size: min(fontSize * 2.5, max(fontSize, gridHeight * 0.82)), italic: false, bold: false, monospace: false)
        let leftBox = left.isEmpty ? nil : layoutText(left, font: delimFont, color: color, trailingPad: fontSize * 0.14)
        let rightBox = right.isEmpty ? nil : layoutText(right, font: delimFont, color: color, leadingPad: fontSize * 0.14)
        let totalWidth = (leftBox?.width ?? 0) + gridBox.width + (rightBox?.width ?? 0)
        let ascent = max(gridBox.ascent, leftBox?.ascent ?? 0, rightBox?.ascent ?? 0)
        let descent = max(gridBox.descent, leftBox?.descent ?? 0, rightBox?.descent ?? 0)

        return MathDisplay(width: totalWidth, ascent: ascent, descent: descent) { ctx, origin in
            var x = origin.x
            let centerShift = (gridBox.ascent - gridBox.descent) / 2
            if let leftBox {
                let dy = centerShift - (leftBox.ascent - leftBox.descent) / 2
                leftBox.draw(in: ctx, at: CGPoint(x: x, y: origin.y - dy))
                x += leftBox.width
            }
            gridBox.draw(in: ctx, at: CGPoint(x: x, y: origin.y))
            x += gridBox.width
            if let rightBox {
                let dy = centerShift - (rightBox.ascent - rightBox.descent) / 2
                rightBox.draw(in: ctx, at: CGPoint(x: x, y: origin.y - dy))
            }
        }
    }

    private static func layoutText(
        _ string: String,
        font: CTFont,
        color: CGColor,
        leadingPad: CGFloat = 0,
        trailingPad: CGFloat = 0
    ) -> MathDisplay {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ]
        let attr = NSAttributedString(string: string, attributes: attributes)
        let line = CTLineCreateWithAttributedString(attr)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        return MathDisplay(width: leadingPad + width + trailingPad, ascent: ascent, descent: descent) { ctx, origin in
            ctx.saveGState()
            // Flip locally so CoreText draws upright in SwiftUI/UIKit top-left coordinates.
            ctx.translateBy(x: origin.x + leadingPad, y: origin.y)
            ctx.scaleBy(x: 1, y: -1)
            ctx.textPosition = .zero
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
    }

    private static func makeFont(size: CGFloat, italic: Bool, bold: Bool, monospace: Bool) -> CTFont {
        if monospace {
            return CTFontCreateUIFontForLanguage(.userFixedPitch, size, nil)
                ?? CTFontCreateWithName("Menlo-Regular" as CFString, size, nil)
        }
        let baseName: String
        if bold && italic {
            baseName = "TimesNewRomanPS-BoldItalicMT"
        } else if bold {
            baseName = "TimesNewRomanPS-BoldMT"
        } else if italic {
            baseName = "TimesNewRomanPS-ItalicMT"
        } else {
            baseName = "TimesNewRomanPSMT"
        }
        return CTFontCreateWithName(baseName as CFString, size, nil)
    }
}
