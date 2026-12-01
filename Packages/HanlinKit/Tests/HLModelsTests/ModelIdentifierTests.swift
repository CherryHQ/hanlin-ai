import Testing
import HLModels

@Test func rawProviderIDsSurviveLocalModelAndAgentNaming() {
    let uuid = "10FBF109-3203-42C9-81BF-22CA86550296"
    for raw in ["Pro/org/model", "vendor/name:edition", "vendor/foo_repeat_v2",
                "m_agent_release", "test_hanlin", "m_agent_" + uuid] {
        for suffix in ["SILICONCLOUD", "CUSTOM_ABCD1234", uuid] {
            let stored = raw + "_repeat_" + suffix
            #expect(ModelIdentifier.wireName(stored) == raw)
            #expect(ModelIdentifier.baseRecordName(stored + "_agent_" + uuid) == stored)
            #expect(ModelIdentifier.wireName(stored + "_agent_" + uuid) == raw)
        }
    }
}

@Test func restoresHistoricalPresetsAndPlainNames() {
    #expect(ModelIdentifier.wireName("glm-4.5-flash_hanlin") == "glm-4.5-flash")
    #expect(ModelIdentifier.wireName("model_repeat_sc") == "model")
    #expect(ModelIdentifier.wireName("model_agent_preview") == "model_agent_preview")
}
