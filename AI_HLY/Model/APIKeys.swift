//
//  APIKeys.swift
//  AI_HLY
//
//  Created by 哆啦好多梦 on 9/2/25.
//
//

import Foundation
import SwiftData
import HLModels

enum APIType: String, CaseIterable, Codable {
    case openAI = "OpenAI"
    case openAIResponse = "OpenAI-Response"
    case gemini = "Gemini"
    case anthropic = "Anthropic"

    func wireFormat(endpoint: URL) -> ModelWireFormat {
        switch self {
        case .openAI:
            return endpoint.host == "api.anthropic.com" && UserDefaults.standard.bool(forKey: "nativeAnthropicMessages") ? .anthropic : .chat
        case .openAIResponse: return .responses
        case .anthropic: return .anthropic
        case .gemini: return .gemini
        }
    }

    var title: String {
        switch self {
        case .openAI: "Chat Completions"
        case .openAIResponse: "Responses"
        case .anthropic: "Anthropic Messages"
        case .gemini: "Gemini"
        }
    }

    var exampleEndpoint: String {
        switch self {
        case .openAI: "https://api.example.com/v1/chat/completions"
        case .openAIResponse: "https://api.example.com/v1/responses"
        case .anthropic: "https://api.example.com/v1/messages"
        case .gemini: "https://api.example.com/v1beta"
        }
    }
}

enum APIFrom: String, CaseIterable, Codable {
    case system = "system"
    case custom = "custom"
}

enum RetiredProvider {
    static func contains(_ company: String?) -> Bool {
        company == "YI" || company == "IFLOW"
    }
}

@Model
class APIKeys {
    static let activeProviders = #Predicate<APIKeys> { $0.company != "YI" && $0.company != "IFLOW" }

    var name: String? = ""
    var company: String? = ""
    var key: String? = ""          // 默认空字符串
    var requestURL: String? = nil
    var isHidden: Bool = true      // 默认 true
    var help: String = ""
    private var apiTypeRawValue: String = APIType.openAI.rawValue
    private var fromRawValue: String = APIFrom.system.rawValue
    var timestamp: Date = Date()
    var bailianEmbeddingHost: String?
    var autoProbeCapabilities: Bool = true

    var apiType: APIType {
        get { APIType(rawValue: apiTypeRawValue) ?? .openAI }
        set { apiTypeRawValue = newValue.rawValue }
    }

    var from: APIFrom {
        get { APIFrom(rawValue: fromRawValue) ?? .system }
        set { fromRawValue = newValue.rawValue }
    }

    public init(
        name: String? = "",
        company: String? = "",
        key: String? = "",
        requestURL: String? = nil,
        isHidden: Bool = true,
        help: String = "",
        apiType: APIType = .openAI,
        from: APIFrom = .system,
        timestamp: Date = Date(),
        autoProbeCapabilities: Bool = true
    ) {
        self.name = name
        self.company = company
        self.key = key
        self.requestURL = requestURL
        self.isHidden = isHidden
        self.help = help
        self.apiTypeRawValue = apiType.rawValue
        self.fromRawValue = from.rawValue
        self.timestamp = timestamp
        self.autoProbeCapabilities = autoProbeCapabilities
    }
}
