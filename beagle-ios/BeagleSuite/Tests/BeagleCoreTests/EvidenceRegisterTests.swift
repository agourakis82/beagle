import Foundation
import Testing
@testable import BeagleCore

/// A VOZ da linha de evidência do card da Frota.
@Suite
struct EvidenceRegisterTests {

    // MARK: - Pure function

    @Test func agentSpeechUsesSpeechRegisterInAnyState() {
        #expect(
            SessionStore.evidenceRegister(loomdKind: "agent_message", confidence: .exact) == .speech
        )
    }

    @Test func operatorPromptsUseSpeechRegister() {
        for kind in ["awaiting_approval", "awaiting_input"] {
            #expect(
                SessionStore.evidenceRegister(loomdKind: kind, confidence: .exact) == .speech,
                "`\(kind)` é uma pergunta DIRIGIDA ao operador"
            )
        }
    }

    @Test func protocolChromeUsesMachineOutputRegister() {
        for kind in ["tool_call", "tool_result", "idle", "turn_ended", "usage", "error"] {
            #expect(
                SessionStore.evidenceRegister(loomdKind: kind, confidence: .exact) == .machineOutput,
                "`\(kind)` não é fala — é máquina relatando"
            )
        }
    }

    @Test func sessionStartedRemainsMachineOutputWhileKindIsAmbiguous() {
        #expect(
            SessionStore.evidenceRegister(loomdKind: "session_started", confidence: .exact) == .machineOutput,
            "o mesmo kind carrega título numa lane de transcrição e um UUID numa lane ACP"
        )
    }

    @Test func unknownOrMissingKindDoesNotPromoteToSpeech() {
        #expect(SessionStore.evidenceRegister(loomdKind: nil, confidence: .exact) == .machineOutput)
        #expect(
            SessionStore.evidenceRegister(loomdKind: "kind_que_ainda_nao_existe", confidence: .exact) == .machineOutput,
            "um binário que não sabe ler um kind novo cala em vez de promover cromo a fala"
        )
    }

    @Test func provenanceTakesPrecedenceOverKind() {
        #expect(
            SessionStore.evidenceRegister(loomdKind: "agent_message", confidence: .inferred) == .machineOutput,
            "texto raspado da tela nunca é lido como fala, mesmo que venha rotulado como tal"
        )
    }

    // MARK: - Wire decoding

    @Test func fullSessionsFrameDecodesLoomdKind() throws {
        let l = try #require(LaneSnapshot(loom: [
            "sid": "claude-2", "title": "claude-2", "state": "running",
            "detail": "Parei de chutar.", "confidence": "exact", "loomdKind": "agent_message",
        ]))
        #expect(l.loomdKind == "agent_message")
        #expect(
            SessionStore.evidenceRegister(loomdKind: l.loomdKind, confidence: l.confidence) == .speech
        )
    }

    @Test func missingFieldInFullFrameStaysNil() {
        let l = LaneSnapshot(loom: [
            "sid": "claude-2", "title": "claude-2", "state": "running", "confidence": "exact",
        ])
        #expect(l?.loomdKind == nil, "um cockpit antigo não pode fazer a Frota afirmar uma voz")
    }

    // MARK: - Single-lane state patch

    @Test @MainActor
    func statePatchDistinguishesMissingKeyFromExplicitNull() {
        let c = FleetStateStore()
        c.handle("""
        {"t":"sessions","sessions":[
          {"sid":"loom-1","title":"loom-1","state":"running","detail":"falando",
           "confidence":"exact","observedAt":1000,"loomdKind":"agent_message"}
        ]}
        """)
        #expect(c.lanes.first?.loomdKind == "agent_message")

        c.handle(#"{"t":"state","sid":"loom-1","state":"running","detail":"ainda falando"}"#)
        #expect(
            c.lanes.first?.loomdKind == "agent_message",
            "chave ausente é silêncio — rebaixar aqui apagaria a voz no primeiro evento"
        )

        c.handle(#"{"t":"state","sid":"loom-1","state":"running","detail":"lido da tela","loomdKind":null}"#)
        #expect(
            c.lanes.first?.loomdKind == nil,
            "`null` explícito é o servidor admitindo que perdeu a fonte — não pode virar `?? old`"
        )
    }
}
