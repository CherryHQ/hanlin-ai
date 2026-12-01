import SwiftUI
import Foundation
import HLMath
import HLTextModel
import HLTextKit

private extension EnvironmentValues {
    @Entry var hanlinMarkdownReferences = MarkdownReferences()
}

private struct DocumentBlocks: View {
    let blocks: [MarkdownLaTeXBlock]
    let fontSize: CGFloat
    let mayHaveReferences: Bool

    var body: some View {
        RenderedBlocks(blocks: blocks, fontSize: fontSize)
            .environment(\.hanlinMarkdownReferences, mayHaveReferences ? MarkdownReferences(in: blocks) : MarkdownReferences())
    }
}

struct MarkdownLaTeXView: View {
    let text: String
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 17
    private let specifiedSize: CGFloat?
    private var fontSize: CGFloat { specifiedSize ?? bodySize }
    let isStreaming: Bool

    init(_ text: String, fontSize: CGFloat? = nil, isStreaming: Bool = false) {
        self.text = text
        self.specifiedSize = fontSize
        self.isStreaming = isStreaming
    }

    var body: some View {
        if isStreaming {
            StreamingBlocks(text: text, fontSize: fontSize)
        } else {
            DocumentBlocks(blocks: MarkdownLaTeXCache.blocks(for: text), fontSize: fontSize, mayHaveReferences: text.contains("]:"))
        }
    }
}

private struct StreamingBlocks: View {
    let text: String
    let fontSize: CGFloat
    @State private var document = StreamingMarkdownDocument()
    @State private var previous = ""
    @State private var blocks: [MarkdownLaTeXBlock] = []

    var body: some View {
        DocumentBlocks(blocks: blocks, fontSize: fontSize, mayHaveReferences: text.contains("]:"))
            .onChange(of: text, initial: true) { _, current in
                // Compare bytes so a combining mark appended across chunks is not lost.
                if current.utf8.starts(with: previous.utf8) {
                    let suffix = current.utf8.dropFirst(previous.utf8.count)
                    document.append(String(decoding: suffix, as: UTF8.self))
                } else {
                    document = StreamingMarkdownDocument()
                    document.append(current)
                }
                previous = current
                blocks = document.blocks
            }
    }
}

private struct RenderedBlocks: View {
    @Environment(\.hanlinMarkdownReferences) private var references
    let blocks: [MarkdownLaTeXBlock]
    let fontSize: CGFloat

    var body: some View {
        let blockSpacing = max(6, fontSize * 0.45)
        return VStack(alignment: .leading, spacing: blockSpacing) {
            ForEach(Array(references.visible(blocks).enumerated()), id: \.offset) { _, block in
                switch block {
                case .htmlLiteral(let source):
                    Text(verbatim: source).font(.system(size: fontSize)).textSelection(.enabled)
                case .referenceDefinition:
                    EmptyView()
                case .list(let list):
                    VStack(alignment: .leading, spacing: list.loose ? blockSpacing : 3) {
                        ForEach(list.items.indices, id: \.self) { index in
                            let item = list.items[index]
                            HStack(alignment: .top, spacing: 7) {
                                if let checked = item.checked {
                                    Image(systemName: checked ? "checkmark.square" : "square")
                                        .accessibilityLabel(checked ? Text("已完成") : Text("未完成"))
                                } else {
                                    if let start = list.start {
                                        Text(verbatim: "\(start + list.items.count - 1)\(list.delimiter)")
                                            .hidden()
                                            .overlay(alignment: .trailing) {
                                                Text(verbatim: "\(start + index)\(list.delimiter)")
                                            }
                                            .monospacedDigit()
                                            .fixedSize()
                                    } else {
                                        Text(verbatim: "•")
                                    }
                                }
                                RenderedBlocks(blocks: item.blocks, fontSize: fontSize)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .font(.system(size: fontSize))
                case .quote(let children):
                    RenderedBlocks(blocks: children, fontSize: fontSize)
                        .frame(minHeight: fontSize, alignment: .leading)
                        .padding(.leading, 12)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(.secondary.opacity(0.45))
                                .frame(width: 3)
                                .accessibilityHidden(true)
                        }
                case .thematicBreak:
                    Divider().accessibilityHidden(true)
                case .heading(let heading):
                    MarkdownHeadingView(heading: heading, fontSize: fontSize)
                case .table(let table):
                    TableBlockView(table: table, fontSize: fontSize)
                case .chart(let chart):
                    MarkdownChartView(chart: chart)
                case .code(let code):
                    CodeBlockView(code: code, fontSize: fontSize)
                case .markdown(let markdownText):
                    ParagraphBlockView(source: markdownText, fontSize: fontSize, references: references).equatable()
                case .paragraph(let content):
                    InlineParagraphView(content: content, fontSize: fontSize)
                case .latexBlock(let latexText):
                    LatexBlockView(content: latexText, fontSize: fontSize)
                case .spacer(let count):
                    Color.clear.frame(height: CGFloat(count) * blockSpacing)
                }
            }
        }
    }
}

private struct ParagraphBlockView: View, Equatable {
    let source: String
    let fontSize: CGFloat
    let references: MarkdownReferences

    var body: some View {
        if let paragraph = MarkdownParagraph(source, references: references) {
            ParagraphTextView(paragraph: paragraph, fontSize: fontSize)
        } else {
            // Keep malformed or incomplete input readable while a response is still arriving.
            Text(references.inlineText(source))
                .font(.system(size: fontSize))
                .textSelection(.enabled)
        }
    }
}

private struct MarkdownHeadingView: View {
    @Environment(\.hanlinMarkdownReferences) private var references
    let heading: MarkdownHeading
    let fontSize: CGFloat

    var body: some View {
        let size = fontSize * [1.7, 1.45, 1.25, 1.1, 1, 1][heading.level - 1]
        let source = heading.source.replacingOccurrences(of: "\n", with: " ")
        let inline = InlineMathParser.parse(source)
        Group {
            if inline.inlineMath.isEmpty {
                Text(references.inlineText(source))
                    .font(.system(size: size, weight: .semibold))
            } else {
                InlineParagraphView(content: inline, fontSize: size)
                    .fontWeight(.semibold)
            }
        }
        .accessibilityAddTraits(.isHeader)
    }
}

private struct TableBlockView: View {
    @Environment(\.hanlinMarkdownReferences) private var references
    let table: MarkdownTable
    let fontSize: CGFloat

    var body: some View {
        ScrollView(.horizontal) {
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                row(table.header, header: true)
                ForEach(table.rows.indices, id: \.self) { index in
                    Divider().gridCellUnsizedAxes(.horizontal)
                    row(table.rows[index], header: false)
                }
            }
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.secondary.opacity(0.25)) }
        }
    }

    private func row(_ values: [String], header: Bool) -> some View {
        GridRow {
            ForEach(table.header.indices, id: \.self) { column in
                let source = column < values.count ? values[column] : ""
                let content = InlineMathParser.parse(source)
                Group {
                    if content.inlineMath.isEmpty {
                        Text(references.inlineText(source))
                            .font(.system(size: fontSize, weight: header ? .semibold : .regular))
                    } else {
                        InlineParagraphView(content: content, fontSize: fontSize)
                    }
                }
                .frame(maxWidth: 340, alignment: alignment(column))
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .gridColumnAlignment(alignment(column).horizontal)
                .accessibilityAddTraits(header ? .isHeader : [])
            }
        }
    }

    private func alignment(_ column: Int) -> Alignment {
        switch table.alignments[column] {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}

private struct InlineParagraphView: View {
    @Environment(\.hanlinMarkdownReferences) private var references
    let content: InlineMathContent
    let fontSize: CGFloat

    var body: some View {
        let inlineSpacing = max(2, fontSize * 0.08)
        let lineSpacing = max(4, fontSize * 0.28)
        let items = InlineContentBuilder.buildItems(from: content, references: references)

        InlineFlowLayout(spacing: inlineSpacing, lineSpacing: lineSpacing) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                switch item {
                case .text(let attributed):
                    Text(attributed)
                        .font(.system(size: fontSize))
                        .foregroundColor(.primary)
                case .math(let latex):
                    HLMathView(latex, fontSize: fontSize, displayMode: false)
                case .lineBreak:
                    Color.clear
                        .frame(width: 0, height: 0)
                        .layoutValue(key: InlineBreakKey.self, value: true)
                        .accessibilityHidden(true)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct LatexBlockView: View {
    let content: String
    let fontSize: CGFloat

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HLMathView(content, fontSize: fontSize * 1.05, displayMode: true)
                .padding(.vertical, fontSize * 0.2)
                .padding(.horizontal, fontSize * 0.2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 完整解析结果的 LRU 缓存（仅主线程访问，无需加锁）。
/// 非流式重建（滚动、contextMenu、兄弟 @State 变化）时复用解析结果，避免重复扫描。
private enum MarkdownLaTeXCache {
    private static var storage: [String: [MarkdownLaTeXBlock]] = [:]
    private static var order: [String] = []
    private static let limit = 64

    static func blocks(for text: String) -> [MarkdownLaTeXBlock] {
        if let cached = storage[text] {
            // 命中：刷新为最近使用
            if let idx = order.firstIndex(of: text) {
                order.remove(at: idx)
                order.append(text)
            }
            return cached
        }

        let parsed = MarkdownLaTeXParser.parseBlocks(text)
        storage[text] = parsed
        order.append(text)

        if order.count > limit {
            let evicted = order.removeFirst()
            storage.removeValue(forKey: evicted)
        }
        return parsed
    }
}

private enum InlineItem {
    case text(AttributedString)
    case math(String)
    case lineBreak
}

private struct InlineContentBuilder {
    static func buildItems(from content: InlineMathContent, references: MarkdownReferences) -> [InlineItem] {
        let attributed = references.inlineText(content.text)
        guard !content.inlineMath.isEmpty else {
            return splitByNewlines(attributed)
        }

        let plain = String(attributed.characters)
        var items: [InlineItem] = []
        var searchStart = plain.startIndex

        for (index, math) in content.inlineMath.enumerated() {
            let token = content.token(for: index)
            guard let tokenRange = plain.range(of: token, range: searchStart..<plain.endIndex) else {
                break
            }
            appendSlice(
                from: attributed,
                plain: plain,
                range: searchStart..<tokenRange.lowerBound,
                to: &items
            )
            items.append(.math(math))
            searchStart = tokenRange.upperBound
        }

        appendSlice(
            from: attributed,
            plain: plain,
            range: searchStart..<plain.endIndex,
            to: &items
        )

        return items
    }

    private static func appendSlice(
        from attributed: AttributedString,
        plain: String,
        range: Range<String.Index>,
        to items: inout [InlineItem]
    ) {
        guard let lower = AttributedString.Index(range.lowerBound, within: attributed),
              let upper = AttributedString.Index(range.upperBound, within: attributed),
              lower < upper else { return }
        let slice = AttributedString(attributed[lower..<upper])
        items.append(contentsOf: splitByNewlines(slice))
    }

    private static func splitByNewlines(_ attributed: AttributedString) -> [InlineItem] {
        let plain = String(attributed.characters)
        var items: [InlineItem] = []
        var searchStart = plain.startIndex

        while let newlineRange = plain.range(of: "\n", range: searchStart..<plain.endIndex) {
            appendTextSlice(
                from: attributed,
                plain: plain,
                range: searchStart..<newlineRange.lowerBound,
                to: &items
            )
            items.append(.lineBreak)
            searchStart = newlineRange.upperBound
        }

        appendTextSlice(
            from: attributed,
            plain: plain,
            range: searchStart..<plain.endIndex,
            to: &items
        )

        return items
    }

    private static func appendTextSlice(
        from attributed: AttributedString,
        plain: String,
        range: Range<String.Index>,
        to items: inout [InlineItem]
    ) {
        guard let lower = AttributedString.Index(range.lowerBound, within: attributed),
              let upper = AttributedString.Index(range.upperBound, within: attributed),
              lower < upper else { return }
        let slice = AttributedString(attributed[lower..<upper])
        if !slice.characters.isEmpty {
            items.append(.text(slice))
        }
    }
}

private struct InlineFlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    /// 缓存每个子视图的度量结果，避免 sizeThatFits 与 placeSubviews 各测量一遍。
    struct Cache {
        var metrics: [InlineFlowMetrics?]
        var maxWidth: CGFloat
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(metrics: Array(repeating: nil, count: subviews.count), maxWidth: .nan)
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        if cache.metrics.count != subviews.count {
            cache.metrics = Array(repeating: nil, count: subviews.count)
            cache.maxWidth = .nan
        }
    }

    private func metrics(
        for index: Int,
        subview: LayoutSubview,
        maxWidth: CGFloat,
        cache: inout Cache
    ) -> InlineFlowMetrics {
        // 宽度变化时整体失效（requiresFullWidth/换行结果与宽度相关）。
        if cache.maxWidth != maxWidth {
            cache.maxWidth = maxWidth
            for i in cache.metrics.indices { cache.metrics[i] = nil }
        }
        if let cached = cache.metrics[index] {
            return cached
        }
        let measured = InlineFlowMetrics.measure(subview, maxWidth: maxWidth)
        cache.metrics[index] = measured
        return measured
    }

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Cache
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rowWidth: CGFloat = 0
        var rowAscent: CGFloat = 0
        var rowDescent: CGFloat = 0
        var maxRowWidth: CGFloat = 0
        var totalHeight: CGFloat = 0
        var rowCount = 0

        func finalizeRow() {
            guard rowWidth > 0 else { return }
            maxRowWidth = max(maxRowWidth, rowWidth)
            totalHeight += rowAscent + rowDescent
            rowWidth = 0
            rowAscent = 0
            rowDescent = 0
            rowCount += 1
        }

        for index in subviews.indices {
            let subview = subviews[index]
            if subview[InlineBreakKey.self] {
                finalizeRow()
                continue
            }

            let metrics = metrics(for: index, subview: subview, maxWidth: maxWidth, cache: &cache)
            if rowWidth > 0 && (metrics.requiresFullWidth || rowWidth + spacing + metrics.size.width > maxWidth) {
                finalizeRow()
            }
            if metrics.requiresFullWidth && rowWidth > 0 {
                finalizeRow()
            }

            if metrics.requiresFullWidth {
                rowWidth = metrics.size.width
                rowAscent = max(rowAscent, metrics.ascent)
                rowDescent = max(rowDescent, metrics.descent)
                finalizeRow()
                continue
            }

            rowWidth += (rowWidth > 0 ? spacing : 0) + metrics.size.width
            rowAscent = max(rowAscent, metrics.ascent)
            rowDescent = max(rowDescent, metrics.descent)
        }

        finalizeRow()
        if rowCount > 1 {
            totalHeight += lineSpacing * CGFloat(rowCount - 1)
        }

        return CGSize(width: maxRowWidth, height: totalHeight)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Cache
    ) {
        let maxWidth = bounds.width
        var x = bounds.minX
        var y = bounds.minY
        var rowItems: [(LayoutSubview, InlineFlowMetrics)] = []
        var rowAscent: CGFloat = 0
        var rowDescent: CGFloat = 0

        func placeRow(addSpacing: Bool) {
            guard !rowItems.isEmpty else { return }
            var currentX = x
            for (subview, metrics) in rowItems {
                let yOffset = rowAscent - metrics.ascent
                subview.place(
                    at: CGPoint(x: currentX, y: y + yOffset),
                    proposal: ProposedViewSize(width: metrics.size.width, height: metrics.size.height)
                )
                currentX += metrics.size.width + spacing
            }
            y += rowAscent + rowDescent + (addSpacing ? lineSpacing : 0)
            rowItems.removeAll()
            rowAscent = 0
            rowDescent = 0
        }

        for index in subviews.indices {
            let subview = subviews[index]
            if subview[InlineBreakKey.self] {
                placeRow(addSpacing: true)
                x = bounds.minX
                continue
            }

            let metrics = metrics(for: index, subview: subview, maxWidth: maxWidth, cache: &cache)
            if !rowItems.isEmpty && (metrics.requiresFullWidth || currentRowWidth(rowItems) + spacing + metrics.size.width > maxWidth) {
                placeRow(addSpacing: true)
                x = bounds.minX
            }

            if metrics.requiresFullWidth {
                rowItems.append((subview, metrics))
                rowAscent = max(rowAscent, metrics.ascent)
                rowDescent = max(rowDescent, metrics.descent)
                placeRow(addSpacing: true)
                x = bounds.minX
                continue
            }

            rowItems.append((subview, metrics))
            rowAscent = max(rowAscent, metrics.ascent)
            rowDescent = max(rowDescent, metrics.descent)
        }

        placeRow(addSpacing: false)
    }

    private func currentRowWidth(_ rowItems: [(LayoutSubview, InlineFlowMetrics)]) -> CGFloat {
        rowItems.reduce(0) { width, item in
            width + item.1.size.width
        } + max(0, CGFloat(rowItems.count - 1)) * spacing
    }
}

private struct InlineFlowMetrics {
    let size: CGSize
    let ascent: CGFloat
    let descent: CGFloat
    let requiresFullWidth: Bool

    static func measure(_ subview: LayoutSubview, maxWidth: CGFloat) -> InlineFlowMetrics {
        let ideal = subview.sizeThatFits(.unspecified)
        var size = ideal
        var fullWidth = false

        if maxWidth.isFinite && size.width > maxWidth {
            size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            fullWidth = true
        }

        let dimensions = subview.dimensions(in: ProposedViewSize(width: size.width, height: size.height))
        var baseline = dimensions[VerticalAlignment.firstTextBaseline]
        if baseline == 0 {
            baseline = size.height
        }
        let ascent = baseline
        let descent = size.height - baseline
        return InlineFlowMetrics(size: size, ascent: ascent, descent: descent, requiresFullWidth: fullWidth)
    }
}

private struct InlineBreakKey: LayoutValueKey {
    static let defaultValue = false
}
