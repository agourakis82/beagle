import Testing
@testable import BeagleCore

@Suite("Conversation cluster routing")
@MainActor
struct ConversationRoutingTests {
    @Test("Local orchestration falls back to the server voice", arguments: ["moe", "local-uncensored"])
    func localModesDoNotForceADirectProviderModel(selection: String) {
        // Regression: MoE forwarded gpt-6.2-astra to a cluster that rejected it with HTTP 400.
        #expect(ConversationStore.clusterVoiceModel(for: selection) == nil)
    }

    @Test("An explicit model is never silently substituted", arguments: [
        "grok", "claude-sonnet-5", "gpt-6.2-astra", "future-provider-model"
    ])
    func explicitModelsRemainSelected(selection: String) {
        #expect(ConversationStore.clusterVoiceModel(for: selection) == selection)
    }

    @Test("Automatic selection remains owned by the server")
    func automaticSelectionUsesServerDefault() {
        #expect(ConversationStore.clusterVoiceModel(for: nil) == nil)
    }
}
