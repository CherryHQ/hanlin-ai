public enum MiniMaxModelRules {
    case m3, flash

    public init?(company: String, model: String) {
        guard company.uppercased() == "MINIMAX" else { return nil }
        switch model {
        case "MiniMax-M3": self = .m3
        case "MiniMax-M3.1-Flash": self = .flash
        default: return nil
        }
    }

    public static let efforts = ["low", "medium", "high", "xhigh", "max"]
    public func effort(_ level: Int) -> String? {
        guard self == .flash, (1...Self.efforts.count).contains(level) else { return nil }
        return Self.efforts[level - 1]
    }

    // Only fully retired pay-as-you-go text models. Legacy music accounts retain access.
    public static let retiredPayAsYouGo: Set<String> = [
        "MiniMax-M2", "MiniMax-M2.1", "MiniMax-M2.1-highspeed", "MiniMax-M2.5",
        "MiniMax-M2.5-highspeed", "MiniMax-M2.7", "MiniMax-M2.7-highspeed", "M2-her"
    ]
}
