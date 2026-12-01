import Foundation

/// Routes lightweight text tasks (title generation, prompt rewriting, search expansion)
/// to Apple's on-device Foundation Models first, falling back seamlessly to cloud models.
public enum LocalTextOptimizer {
    public static let preferOnDeviceKey = "hanlin.preferOnDeviceFoundationModel"

    public static var preferOnDevice: Bool {
        UserDefaults.standard.object(forKey: preferOnDeviceKey) == nil
            ? true
            : UserDefaults.standard.bool(forKey: preferOnDeviceKey)
    }

    public static func run(
        prompt: String,
        instructions: String,
        preferOnDevice: Bool = Self.preferOnDevice,
        onDevice: @Sendable (String, String) async throws -> String = { p, i in
            try await FoundationModelService.generate(prompt: p, instructions: i)
        },
        cloudFallback: @Sendable () async throws -> String
    ) async throws -> (text: String, usedOnDevice: Bool) {
        if preferOnDevice {
            if let local = try? await onDevice(prompt, instructions) {
                let cleaned = local.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    return (cleaned, true)
                }
            }
        }
        let remote = try await cloudFallback()
        return (remote, false)
    }
}
