import Foundation

/// The displayed proposal and the object passed to the writer are the same immutable value.
public struct CalendarWriteDraft: Equatable, Sendable {
    public enum Kind: String, Sendable { case calendar, reminder }
    public let kind: Kind
    public let title: String
    public let start: Date?
    public let end: Date?
    public let due: Date?
    public let location: String?
    public let notes: String?
    public let priority: Int?
    public let minutes: Int?

    public enum Failure: LocalizedError {
        case invalid(String), declined
        public var errorDescription: String? {
            switch self {
            case .invalid(let field): "Invalid event field: " + field
            case .declined: "The user declined the proposed write."
            }
        }
    }

    public init(arguments: String) throws {
        guard let fields = try JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String: Any],
              let rawKind = fields["type"] as? String, let kind = Kind(rawValue: rawKind.lowercased()),
              let title = fields["title"] as? String, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw Failure.invalid("type/title") }
        func string(_ field: String) throws -> String? {
            guard let value = fields[field], !(value is NSNull) else { return nil }
            guard let value = value as? String else { throw Failure.invalid(field) }
            return value.isEmpty ? nil : value
        }
        func date(_ field: String) throws -> Date? {
            guard let value = try string(field) else { return nil }
            let formatter = ISO8601DateFormatter()
            if let date = formatter.date(from: value) { return date }
            formatter.formatOptions.insert(.withFractionalSeconds)
            guard let date = formatter.date(from: value) else { throw Failure.invalid(field) }
            return date
        }
        func integer(_ field: String) throws -> Int? {
            guard let value = fields[field], !(value is NSNull) else { return nil }
            if let number = value as? NSNumber, String(cString: number.objCType) != "c", let result = number as? Int { return result }
            if let text = value as? String, let result = Int(text) { return result }
            throw Failure.invalid(field)
        }
        self.kind = kind
        self.title = title
        notes = try string("notes")
        start = kind == .calendar ? try date("start_date") : nil
        end = kind == .calendar ? try date("end_date") : nil
        location = kind == .calendar ? try string("location") : nil
        due = kind == .reminder ? try date("due_date") : nil
        priority = kind == .reminder ? try integer("priority") : nil
        minutes = kind == .reminder ? try integer("reminder_minutes") : nil
        if kind == .calendar {
            guard let start, let end, end >= start else { throw Failure.invalid("start_date/end_date") }
        }
        if let priority, !(0...9).contains(priority) { throw Failure.invalid("priority") }
        if let minutes, minutes < 0 { throw Failure.invalid("reminder_minutes") }
    }

    @MainActor public func perform<T>(approve: (Self) async -> Bool, write: (Self) async throws -> T) async throws -> T {
        try Task.checkCancellation()
        let accepted = await approve(self)
        try Task.checkCancellation()
        guard accepted else { throw Failure.declined }
        return try await write(self)
    }
}
