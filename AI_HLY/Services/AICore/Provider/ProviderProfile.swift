import HLModels

extension ProviderProfile {
    static func make(for modelInfo: AllModels, format: ModelWireFormat = .chat) -> ProviderProfile {
        ProviderProfile(company: modelInfo.company ?? "UNKNOWN", model: restoreBaseModelName(from: modelInfo.name ?? ""), format: format)
    }
}
