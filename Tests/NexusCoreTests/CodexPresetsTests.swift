import Testing
@testable import NexusCore

struct CodexPresetsTests {
    @Test func mapsAvailableModelsInCatalogOrder() {
        let result = CodexPresets.resolve(["gpt-6.3-astra", "gpt-6.1-terra", "gpt-6-luna", "gpt-6.2-sol", "gpt-5.6-luna"])
        #expect(result == ["gpt-6-luna", "gpt-6.1-terra", "gpt-6.2-sol", "gpt-6.3-astra"])
    }

    @Test func missingModelsStayUnavailable() {
        #expect(CodexPresets.resolve(["gpt-6.1-terra"]) == [nil, "gpt-6.1-terra", nil, nil])
    }
}
