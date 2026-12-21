import Testing
@testable import NexusCore

struct CodexPresetsTests {
    private let catalog = [
        "gpt-6.3-astra", "gpt-6.2-astra", "gpt-6.2-sol", "gpt-6.1-terra",
        "gpt-6.1-sol", "gpt-6-astra", "gpt-6-sol", "gpt-6-luna", "gpt-5.6-luna"
    ]

    @Test func eachPresetMatchesOnlyItsModelFamily() {
        #expect(catalog.filter(CodexPreset.easy.matches) == ["gpt-6-luna", "gpt-5.6-luna"])
        #expect(catalog.filter(CodexPreset.medium.matches) == ["gpt-6.1-terra"])
        #expect(catalog.filter(CodexPreset.hard.matches) == ["gpt-6.2-sol", "gpt-6.1-sol", "gpt-6-sol"])
        #expect(catalog.filter(CodexPreset.complex.matches) == ["gpt-6.3-astra", "gpt-6.2-astra", "gpt-6-astra"])
    }

    @Test func keepsPreferredDefaultsWhenAvailable() {
        #expect(CodexPreset.allCases.map { $0.defaultModel(in: catalog.reversed()) }
            == ["gpt-5.6-luna", "gpt-6.1-terra", "gpt-6.2-sol", "gpt-6.3-astra"])
    }

    @Test func fallsBackWithinTheFamily() {
        #expect(CodexPreset.complex.defaultModel(in: ["gpt-6.2-sol", "gpt-6.2-astra", "gpt-6-astra"]) == "gpt-6.2-astra")
        #expect(CodexPreset.complex.defaultModel(in: ["gpt-6.2-sol"]) == nil)
    }
}
