import Charts
import SwiftUI
import HLTextModel

public struct MarkdownChartView: View {
    private let chart: MarkdownChart
    public init(chart: MarkdownChart) { self.chart = chart }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title = chart.title, !title.isEmpty {
                Text(verbatim: title).font(.headline).accessibilityAddTraits(.isHeader)
            }
            Chart {
                ForEach(chart.points.indices, id: \.self) { index in
                    let point = chart.points[index]
                    switch point.x {
                    case .number(let n): marks(point, x: .value(chart.x, n))
                    case .category(let s): marks(point, x: .value(chart.x, s))
                    }
                }
            }
            .chartXAxisLabel(chart.x)
            .chartYAxisLabel(chart.y)
            .frame(height: 220)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ChartContentBuilder private func marks<Value: Plottable>(_ point: MarkdownChart.Point, x: PlottableValue<Value>) -> some ChartContent {
        let y = PlottableValue.value(chart.y, point.y)
        if let group = point.series, let field = chart.series {
            switch chart.mark {
            case .bar: BarMark(x: x, y: y).foregroundStyle(by: .value(field, group)).position(by: .value(field, group))
            case .line: LineMark(x: x, y: y, series: .value(field, group)).foregroundStyle(by: .value(field, group))
            case .point: PointMark(x: x, y: y).foregroundStyle(by: .value(field, group))
            case .area: AreaMark(x: x, y: y, stacking: .unstacked).foregroundStyle(by: .value(field, group))
            }
        } else {
            switch chart.mark {
            case .bar: BarMark(x: x, y: y)
            case .line: LineMark(x: x, y: y)
            case .point: PointMark(x: x, y: y)
            case .area: AreaMark(x: x, y: y)
            }
        }
    }
}
