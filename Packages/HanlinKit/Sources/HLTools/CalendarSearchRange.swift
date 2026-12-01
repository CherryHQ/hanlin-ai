import Foundation

/// Inclusive local Gregorian dates from the calendar tool, represented as a half-open interval.
public struct CalendarSearchRange: Sendable {
    public let start: Date?
    public let endExclusive: Date?
    public enum Failure: Error { case invalidDate }

    public init(start: String?, end: String?, timeZone: TimeZone = .current) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        func parse(_ value: String?) throws -> Date? {
            guard let value, !value.isEmpty else { return nil }
            guard let date = formatter.date(from: value), formatter.string(from: date) == value else {
                throw Failure.invalidDate
            }
            return calendar.startOfDay(for: date)
        }
        self.start = try parse(start)
        if let last = try parse(end) {
            guard let next = calendar.date(byAdding: .day, value: 1, to: last),
                  self.start.map({ $0 < next }) ?? true else { throw Failure.invalidDate }
            endExclusive = next
        } else { endExclusive = nil }
    }

    public func contains(_ date: Date?) -> Bool {
        guard let date else { return start == nil && endExclusive == nil }
        return (start.map { date >= $0 } ?? true) && (endExclusive.map { date < $0 } ?? true)
    }

    public func overlaps(start eventStart: Date, end eventEnd: Date) -> Bool {
        if eventEnd <= eventStart { return contains(eventStart) }
        return (start.map { eventEnd > $0 } ?? true) && (endExclusive.map { eventStart < $0 } ?? true)
    }
}
