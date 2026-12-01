import CoreFoundation
import Foundation

/// Validates the schema keywords used in the app's advertised tool definitions.
public struct ToolArgumentSchema {
    private let parameters: [String: Any]

    public init(parameters: [String: Any]) { self.parameters = parameters }

    public func violation(in arguments: String) -> String? {
        guard let value = try? JSONSerialization.jsonObject(with: Data(arguments.utf8), options: .fragmentsAllowed)
        else { return "Expected JSON at $." }
        return violation(value, parameters, at: "$")
    }

    private func violation(_ value: Any, _ schema: [String: Any], at path: String) -> String? {
        let type = schema["type"] as? String
        switch type {
        case "object":
            guard let object = value as? [String: Any] else { break }
            for key in schema["required"] as? [String] ?? [] where object[key] == nil {
                return "Missing required field \(path).\(key)."
            }
            let properties = schema["properties"] as? [String: [String: Any]] ?? [:]
            for key in object.keys.sorted() {
                if let field = properties[key], let child = object[key],
                   let issue = violation(child, field, at: "\(path).\(key)") { return issue }
            }
            return nil
        case "array":
            guard let array = value as? [Any] else { break }
            if let item = schema["items"] as? [String: Any] {
                for (index, element) in array.enumerated() {
                    if let issue = violation(element, item, at: "\(path)[\(index)]") { return issue }
                }
            }
            return nil
        case "string":
            guard let string = value as? String else { break }
            if let options = schema["enum"] as? [String], !options.contains(string) {
                return "Expected one of \(options.joined(separator: ", ")) at \(path)."
            }
            if let format = schema["format"] as? String, !valid(string, format: format) {
                return "Expected \(format) at \(path)."
            }
            return nil
        case "integer", "number":
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { break }
            if let minimum = schema["minimum"] as? NSNumber, number.compare(minimum) == .orderedAscending {
                return "Expected at least \(minimum) at \(path)."
            }
            if let maximum = schema["maximum"] as? NSNumber, number.compare(maximum) == .orderedDescending {
                return "Expected at most \(maximum) at \(path)."
            }
            if type == "integer" {
                var decimal = number.decimalValue
                var rounded = Decimal()
                NSDecimalRound(&rounded, &decimal, 0, .plain)
                guard rounded == decimal else { break }
            }
            return nil
        default:
            return "Unsupported parameter schema at \(path)."
        }
        return "Expected \(type ?? "value") at \(path)."
    }

    private func valid(_ string: String, format: String) -> Bool {
        switch format {
        case "date":
            guard string.wholeMatch(of: /[0-9]{4}-[0-9]{2}-[0-9]{2}/) != nil else { return false }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyy-MM-dd"
            guard let date = formatter.date(from: string) else { return false }
            return formatter.string(from: date) == string
        case "date-time":
            guard string.wholeMatch(of: /[0-9]{4}-[0-9]{2}-[0-9]{2}[Tt]([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](\.[0-9]+)?([Zz]|[+-]([01][0-9]|2[0-3]):[0-5][0-9])/) != nil else { return false }
            return valid(String(string.prefix(10)), format: "date")
        default: return true
        }
    }
}
