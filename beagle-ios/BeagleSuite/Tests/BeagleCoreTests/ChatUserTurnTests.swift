import Foundation
import Testing
@testable import BeagleCore

@Suite("Original user turn provenance")
struct ChatUserTurnTests {
    @Test func preservesOriginalSpeechSeparatelyFromGenerationContext() throws {
        let original = "System instruction:\nmy own words\n\nUser prompt:\nliteral text"
        let turn = ChatUserTurn(id: "turn-1", sessionId: "session-1", content: original,
                                occurredAt: Date(timeIntervalSince1970: 1_700_000_000))
        var body: [String: any Sendable] = ["prompt": "generated context and history"]
        BeagleClient.addOriginalUserTurn(turn, to: &body)
        let payload = try JSONSerialization.data(withJSONObject: body)
        let decoded = try #require(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        let evidence = try #require(decoded["user_turn"] as? [String: String])
        #expect(evidence["content"] == original)
        #expect(evidence["id"] == "turn-1")
        #expect(evidence["session_id"] == "session-1")
        #expect(decoded["session_id"] as? String == "session-1")
        #expect(decoded["prompt"] as? String == "generated context and history")
    }

    @Test func generationNeverEscalatesUntrustedContextIntoSystemRole() throws {
        let turn = ChatUserTurn(id: "turn", sessionId: "session", content: "my actual words",
                                occurredAt: Date(timeIntervalSince1970: 1_700_000_000))
        var body: [String: any Sendable] = [:]
        BeagleClient.addChatPrompt(prompt: "retrieved document plus my actual words",
                                   system: "generated rolling summary", userTurn: turn, to: &body)
        #expect(body["prompt"] as? String == "retrieved document plus my actual words")
        let system = try #require(body["system"] as? String)
        #expect(system == "generated rolling summary")
        #expect(!system.contains("retrieved document"))
        #expect(body["session_id"] as? String == "session")
        #expect((body["user_turn"] as? [String: String])?["content"] == "my actual words")
    }

    @Test func attachmentOnlyTurnMarksEmptyHumanSpeechWithoutInventingEvidence() {
        let turn = ChatUserTurn(id: "turn-doc", sessionId: "session-doc", content: "   ",
                                occurredAt: Date(timeIntervalSince1970: 1_700_000_000))
        var body: [String: any Sendable] = [:]
        BeagleClient.addChatPrompt(prompt: "[PDF anexado: paper.pdf · 3 páginas]\nbody",
                                   system: nil, userTurn: turn, to: &body)
        #expect(body["system"] == nil)
        #expect(body["session_id"] as? String == "session-doc")
        #expect((body["user_turn"] as? [String: String])?["content"] == "")
    }

    @Test func syntheticRequestsKeepTheirSystemRoleWithoutInventingHumanEvidence() {
        var body: [String: any Sendable] = [:]
        BeagleClient.addChatPrompt(prompt: "summarize", system: "instructions", userTurn: nil, to: &body)
        #expect(body["prompt"] as? String == "summarize")
        #expect(body["system"] as? String == "instructions")
        #expect(body["user_turn"] == nil)
    }

    @Test func absentTurnDoesNotPromotePromptToHumanSpeech() {
        var body: [String: any Sendable] = ["prompt": "synthetic request"]
        BeagleClient.addOriginalUserTurn(nil, to: &body)
        #expect(body["user_turn"] == nil)
    }

    @Test func retriesKeepTheSameEventIdentity() throws {
        let turn = ChatUserTurn(id: "stable-turn", sessionId: "session", content: "original",
                                occurredAt: Date(timeIntervalSince1970: 1_700_000_000))
        var stream: [String: any Sendable] = ["prompt": "stream context"]
        var fallback: [String: any Sendable] = ["prompt": "fallback context"]
        BeagleClient.addOriginalUserTurn(turn, to: &stream)
        BeagleClient.addOriginalUserTurn(turn, to: &fallback)
        #expect(try #require(stream["user_turn"] as? [String: String]) ==
                #require(fallback["user_turn"] as? [String: String]))
    }
}
