/// Consumes decoded SSE lines without their line terminators.
public struct SSEParser {
    public struct Event: Equatable, Sendable {
        public let name: String
        public let data: String
        public let lastEventID: String
        public let retryMilliseconds: Int?
    }

    public private(set) var lastEventID = ""
    public private(set) var retryMilliseconds: Int?
    private var pendingID = ""
    private var name = ""
    private var data: [String] = []
    var hasPendingFields = false

    public init() {}

    public mutating func consume(line: String) -> Event? {
        if line.isEmpty {
            lastEventID = pendingID
            defer {
                name = ""
                data.removeAll(keepingCapacity: true)
                hasPendingFields = false
            }
            guard !data.isEmpty else { return nil }
            return Event(name: name.isEmpty ? "message" : name, data: data.joined(separator: "\n"),
                         lastEventID: lastEventID, retryMilliseconds: retryMilliseconds)
        }

        // Delimiters are ASCII code points, even next to a Unicode combining mark.
        let bytes = line.utf8
        let separator = bytes.firstIndex(of: 58) ?? bytes.endIndex
        let field = String(decoding: bytes[..<separator], as: UTF8.self)
        var value = bytes[separator...].dropFirst()
        if value.first == 32 { value = value.dropFirst() }
        switch field {
        case "event":
            hasPendingFields = true
            name = String(decoding: value, as: UTF8.self)
        case "data":
            hasPendingFields = true
            data.append(String(decoding: value, as: UTF8.self))
        case "id":
            hasPendingFields = true
            if !value.contains(0) { pendingID = String(decoding: value, as: UTF8.self) }
        case "retry":
            hasPendingFields = true
            if !value.isEmpty, value.allSatisfy({ (48...57).contains($0) }),
               let interval = Int(String(decoding: value, as: UTF8.self)) {
                retryMilliseconds = interval
            }
        default: break
        }
        return nil
    }
}
