import Testing
import HLTextModel

private let chartJSON = #"{"mark":"line","title":"Trend","x":"time","y":"value","series":"team","data":[{"time":1,"value":-2,"team":"A"},{"time":2,"value":3.5,"team":"B"}]}"#

@Test func completeChartFenceBecomesNativeOnlyWithUsableRows() throws {
    let source = "```chart\n" + chartJSON + "\n```"
    guard case .chart(let chart) = MarkdownLaTeXParser.parseBlocks(source).first else { Issue.record("Missing chart"); return }
    #expect(chart.mark == .line && chart.title == "Trend")
    #expect(chart.points.map(\.x) == [.number(1), .number(2)])
    #expect(chart.points.map(\.y) == [-2, 3.5])
    #expect(chart.points.map(\.series) == ["A", "B"])
    var stream = StreamingMarkdownDocument()
    stream.append("```chart\n" + chartJSON + "\n")
    guard case .code = stream.blocks.first else { Issue.record("Unclosed chart should remain code"); return }
    stream.append("```")
    #expect(stream.blocks == MarkdownLaTeXParser.parseBlocks(source))
}

@Test func malformedChartDoesNotHideTheModelOutput() {
    let cases = [
        chartJSON.replacingOccurrences(of: "\"value\":3.5", with: "\"value\":true"),
        chartJSON.replacingOccurrences(of: "\"time\":2", with: "\"time\":\"tomorrow\""),
        chartJSON.replacingOccurrences(of: "\"team\":\"A\"", with: "\"other\":\"A\""),
        chartJSON.replacingOccurrences(of: "\"line\"", with: "\"unsupported\""),
        "{"
    ]
    for json in cases {
        guard case .code(let source) = MarkdownLaTeXParser.parseBlocks("```chart\n" + json + "\n```").first else {
            Issue.record("Invalid chart should remain readable"); continue
        }
        #expect(source.text.contains(json))
    }
}

@Test func categoricalChartsPreserveCategoryOrder() throws {
    for mark in ["bar", "line", "point", "area"] {
        let source = #"{"mark":"MARK","x":"x","y":"y","data":[{"x":"五月","y":3},{"x":"六月","y":4}]}"#.replacingOccurrences(of: "MARK", with: mark)
        let chart = try #require(MarkdownChart(json: source))
        #expect(chart.points.map(\.x) == [.category("五月"), .category("六月")])
    }
}
