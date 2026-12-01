import Foundation

/// A fenced chart describes rows with named x, y, and optional series columns.
public struct MarkdownChart: Equatable, Sendable {
    public enum Mark: String, Sendable { case bar, line, point, area }
    public enum X: Equatable, Sendable { case number(Double), category(String) }
    public struct Point: Equatable, Sendable {
        public let x: X
        public let y: Double
        public let series: String?
    }

    public let mark: Mark
    public let x: String
    public let y: String
    public let series: String?
    public let title: String?
    public let points: [Point]

    private enum Cell: Decodable {
        case number(Double), string(String), unused
        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let n = try? value.decode(Double.self), n.isFinite { self = .number(n) }
            else if let s = try? value.decode(String.self) { self = .string(s) }
            else { self = .unused }
        }
    }

    private struct Spec: Decodable {
        let mark: String
        let x: String
        let y: String
        let series: String?
        let title: String?
        let data: [[String: Cell]]
    }

    public init?(json: String) {
        guard json.utf8.count <= 512 * 1024, let spec = try? JSONDecoder().decode(Spec.self, from: Data(json.utf8)),
              let mark = Mark(rawValue: spec.mark), !spec.x.isEmpty, !spec.y.isEmpty,
              !spec.data.isEmpty, spec.data.count <= 2048 else { return nil }
        var points: [Point] = []
        var numericX: Bool?
        for row in spec.data {
            guard case let .number(value) = row[spec.y] else { return nil }
            let x: X
            let numeric: Bool
            switch row[spec.x] {
            case .number(let n): x = .number(n); numeric = true
            case .string(let s): x = .category(s); numeric = false
            default: return nil
            }
            if let numericX, numericX != numeric { return nil }
            numericX = numeric
            var group: String?
            if let key = spec.series {
                guard case let .string(s) = row[key], !s.isEmpty else { return nil }
                group = s
            }
            points.append(Point(x: x, y: value, series: group))
        }
        self.mark = mark
        self.x = spec.x
        self.y = spec.y
        self.series = spec.series
        self.title = spec.title
        self.points = points
    }
}
