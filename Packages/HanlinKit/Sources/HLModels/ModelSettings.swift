/// Read-through settings; the host app owns persistence and credentials.
public protocol ModelSettings {
    func apiKey(for company: String) -> String?
    func requestURL(for company: String) -> String?
    var isBilingualSearchEnabled: Bool { get }
    var isMemoryEnabled: Bool { get }
    var isCrossMemoryEnabled: Bool { get }
    var isMapEnabled: Bool { get }
    var isCalendarEnabled: Bool { get }
    var isHealthEnabled: Bool { get }
    var isCodeEnabled: Bool { get }
    var isSearchEnabled: Bool { get }
    var isKnowledgeEnabled: Bool { get }
    var isWeatherEnabled: Bool { get }
    var isCanvasEnabled: Bool { get }
    var searchCount: Int { get }
    var knowledgeCount: Int { get }
    var knowledgeSimilarity: Double { get }
}
