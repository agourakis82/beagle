//
//  ThinkTests.swift
//  Local model <think> blocks must never appear in chat bubbles, including partial streaming chunks.
//

import Testing
@testable import BeagleCore

@Test("bloco fechado some")
func closedBlockIsStripped() {
    let raw = "<think>The user is asking about a dose. Let me check the excerpt.</think>Você precisa de 30 mg."
    #expect(ConversationStore.stripReasoning(raw) == "Você precisa de 30 mg.")
}

@Test("bloco AINDA ABERTO não vaza — é o caso do streaming")
func unclosedStreamingBlockDoesNotLeak() {
    let raw = "<think>The user seems distressed. I should be warm and not"
    #expect(ConversationStore.stripReasoning(raw).isEmpty)
}

@Test("texto antes de abrir o bloco é preservado")
func textBeforeOpenBlockIsPreserved() {
    let raw = "Estou aqui.<think>now let me think about the dose"
    #expect(ConversationStore.stripReasoning(raw) == "Estou aqui.")
}

@Test("resposta sem raciocínio passa intacta")
func plainReplyPassesThroughUnchanged() {
    let text = "Estou aqui com você. Não vou te dar número sem fonte."
    #expect(ConversationStore.stripReasoning(text) == text)
}

@Test("dois blocos somem os dois")
func multipleBlocksAreBothStripped() {
    let raw = "<think>primeiro</think>Olá.<think>segundo</think> Tudo bem?"
    let result = ConversationStore.stripReasoning(raw)
    #expect(!result.contains("primeiro") && !result.contains("segundo"))
    #expect(result.contains("Olá") && result.contains("Tudo bem"))
}
