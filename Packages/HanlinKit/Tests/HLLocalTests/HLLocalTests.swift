import Foundation
import Testing
@testable import HLLocal

@Test func localTextOptimizerPrefersOnDeviceAndFallsBackToCloud() async throws {
    let onDeviceResult = try await LocalTextOptimizer.run(
        prompt: "Summarize meeting",
        instructions: "Return a short title",
        preferOnDevice: true,
        onDevice: { _, _ in "  Weekly Sync  " },
        cloudFallback: { Issue.record("Should not call cloud when on-device succeeds"); return "Cloud" }
    )
    #expect(onDeviceResult.text == "Weekly Sync")
    #expect(onDeviceResult.usedOnDevice)

    let fallbackResult = try await LocalTextOptimizer.run(
        prompt: "Summarize meeting",
        instructions: "Return a short title",
        preferOnDevice: true,
        onDevice: { _, _ in throw HLLocalError.unavailable("Not supported") },
        cloudFallback: { "Cloud Sync" }
    )
    #expect(fallbackResult.text == "Cloud Sync")
    #expect(!fallbackResult.usedOnDevice)

    let disabledLocal = try await LocalTextOptimizer.run(
        prompt: "Summarize meeting",
        instructions: "Return a short title",
        preferOnDevice: false,
        onDevice: { _, _ in Issue.record("Should skip on-device when disabled"); return "Local" },
        cloudFallback: { "Cloud Only" }
    )
    #expect(disabledLocal.text == "Cloud Only")
    #expect(!disabledLocal.usedOnDevice)
}

@Test func offlineTranslationNormalizesCommonLanguageLabels() {
    #expect(OfflineTranslationService.normalizedIdentifier(for: "中文") == "zh-Hans")
    #expect(OfflineTranslationService.normalizedIdentifier(for: "English") == "en")
    #expect(OfflineTranslationService.normalizedIdentifier(for: "日语") == "ja")
    #expect(OfflineTranslationService.normalizedIdentifier(for: "fr") == "fr")
}
