import Foundation
import Testing
@testable import BeagleCore

/// Single-lane state patch (`{t:"state"}`) and `loomd` health tracking in `FleetStateStore`.
@Suite
@MainActor
struct FleetStateStoreTests {

    private func store(exactLane sid: String) -> FleetStateStore {
        let s = FleetStateStore(endpoint: FleetEndpoint(host: "h", scheme: "ws", token: "t"))
        s.handle("""
        {"t":"sessions","sessions":[
          {"sid":"\(sid)","title":"\(sid)","state":"waiting","detail":"aprovar?",
           "confidence":"exact","observedAt":1000},
          {"sid":"claude-1","title":"claude-1","state":"running","detail":"…","observedAt":1000}
        ]}
        """)
        return s
    }

    @Test func sessionsFrameCarriesBothProvenancesAtOnce() {
        let s = store(exactLane: "loom-1")
        #expect(s.lanes.count == 2)
        #expect(s.lanes.first(where: { $0.sid == "loom-1" })?.confidence == .exact)
        #expect(s.lanes.first(where: { $0.sid == "claude-1" })?.confidence == .inferred)
    }

    @Test func statePatchWithoutConfidencePreservesLaneProvenance() {
        let s = store(exactLane: "loom-1")
        s.handle(#"{"t":"state","sid":"loom-1","state":"running","detail":"trabalhando"}"#)
        let lane = s.lanes.first { $0.sid == "loom-1" }
        #expect(lane?.state == .running, "o patch precisa ter sido aplicado de fato")
        #expect(lane?.confidence == .exact)
    }

    // MARK: - acceptedCapability(for:)

    @Test func acceptedCapabilityReturnsValueForPresentLane() {
        let s = store(exactLane: "loom-1")
        s.handle("""
        {"t":"sessions","sessions":[
          {"sid":"loom-1","title":"loom-1","state":"waiting","detail":"aprovar?",
           "confidence":"exact","observedAt":1000,"aceita":"redireciona"},
          {"sid":"claude-1","title":"claude-1","state":"running","detail":"…","observedAt":1000}
        ]}
        """)
        #expect(s.acceptedCapability(for: "loom-1") == .redirect)
    }

    @Test func acceptedCapabilityReturnsNilForAbsentLane() {
        let s = store(exactLane: "loom-1")
        #expect(s.acceptedCapability(for: "não-existe") == nil)
    }

    @Test func acceptedCapabilityReturnsNilForPresentLaneWithoutDeclaredCapability() {
        let s = FleetStateStore(endpoint: FleetEndpoint(host: "h", scheme: "ws", token: "t"))
        s.handle("""
        {"t":"sessions","sessions":[
          {"sid":"loom-1","title":"loom-1","state":"waiting","detail":"aprovar?",
           "confidence":"exact","observedAt":1000,"aceita":"redireciona"},
          {"sid":"claude-1","title":"claude-1","state":"running","detail":"…","observedAt":1000}
        ]}
        """)
        #expect(s.acceptedCapability(for: "claude-1") == nil, "presente, mas sem aceita declarado — nil, não a da primeira lane")
    }

    @Test func statePatchThatDeclaresConfidenceWins() {
        let s = store(exactLane: "loom-1")
        s.handle(#"{"t":"state","sid":"loom-1","state":"idle","confidence":"inferred"}"#)
        #expect(s.lanes.first { $0.sid == "loom-1" }?.confidence == .inferred)
        let d = store(exactLane: "loom-1")
        d.handle(#"{"t":"state","sid":"loom-1","state":"idle","confidence":"talvez"}"#)
        #expect(d.lanes.first { $0.sid == "loom-1" }?.confidence == .exact)
    }

    @Test func patchNeverPromotesScrapedLaneToExactByAccident() {
        let s = store(exactLane: "loom-1")
        s.handle(#"{"t":"state","sid":"claude-1","state":"waiting","detail":"Do you want to proceed?"}"#)
        #expect(s.lanes.first { $0.sid == "claude-1" }?.confidence == .inferred)
    }

    // MARK: - Approval payload survival across single-lane patches

    private func storeWithApproval() -> FleetStateStore {
        let s = FleetStateStore(endpoint: FleetEndpoint(host: "h", scheme: "ws", token: "t"))
        s.handle("""
        {"t":"sessions","sessions":[
          {"sid":"loom-1","title":"loom-1","state":"waiting",
           "detail":"Press enter to confirm or esc to cancel",
           "diff":"diff --git a/x b/x\\n@@ -0,0 +1 @@\\n+oi\\n","approvalKind":"patch",
           "confidence":"exact","observedAt":1000}
        ]}
        """)
        return s
    }

    @Test func patchWithoutDiffPreservesPreviousPatch() throws {
        let s = storeWithApproval()
        let before = try #require(s.lanes.first { $0.sid == "loom-1" }?.diff)
        s.handle(#"{"t":"state","sid":"loom-1","state":"waiting","detail":"ainda esperando"}"#)
        let lane = try #require(s.lanes.first { $0.sid == "loom-1" })
        #expect(lane.detail == "ainda esperando", "o patch precisa ter sido aplicado de fato")
        #expect(lane.diff == before, "o silêncio sobre o diff não pode apagar o diff")
    }

    @Test func patchWithoutApprovalKindPreservesPreviousKind() {
        let s = storeWithApproval()
        s.handle(#"{"t":"state","sid":"loom-1","state":"waiting","detail":"ainda esperando"}"#)
        #expect(s.lanes.first { $0.sid == "loom-1" }?.approvalKind == .patch)
    }

    @Test func patchExplicitlyClearingApprovalNullifiesDiffAndKind() throws {
        let s = storeWithApproval()
        s.handle(#"{"t":"state","sid":"loom-1","state":"running","diff":null,"approvalKind":null}"#)
        let lane = try #require(s.lanes.first { $0.sid == "loom-1" })
        #expect(lane.diff == nil)
        #expect(lane.approvalKind == nil)
    }

    @Test func patchWithNewDiffReplacesPreviousDiff() throws {
        let s = storeWithApproval()
        s.handle(#"{"t":"state","sid":"loom-1","state":"waiting","diff":"diff --git a/y b/y\n","approvalKind":"command"}"#)
        let lane = try #require(s.lanes.first { $0.sid == "loom-1" })
        #expect(lane.diff == "diff --git a/y b/y\n")
        #expect(lane.approvalKind == .command)
    }

    // MARK: - Loomd health across frames

    private func healthyFrame() -> String {
        """
        {"t":"sessions","sessions":[
          {"sid":"loom-1","title":"loom-1","state":"waiting","detail":"aprovar?",
           "confidence":"exact","observedAt":1000},
          {"sid":"claude-1","title":"claude-1","state":"running","detail":"…","observedAt":1000}
        ],"loomd":{"mode":"observed","truthMode":"observed","observedAt":1000,"readAt":1000,
          "lanes":1,"lost":[],"error":null}}
        """
    }

    private func downFrame(lost: String = #"["loom-1"]"#) -> String {
        """
        {"t":"sessions","sessions":[
          {"sid":"claude-1","title":"claude-1","state":"running","detail":"…","observedAt":2000}
        ],"loomd":{"mode":"down","truthMode":"unknown","observedAt":1000,"readAt":2000,
          "lanes":0,"lost":\(lost),
          "error":"loomd não respondeu em 127.0.0.1:4400 dentro do pod (bloco vazio ou fora do contrato)"}}
        """
    }

    @Test func sessionsFrameCarriesLoomdHealth() {
        let s = FleetStateStore(endpoint: FleetEndpoint(host: "h", scheme: "ws", token: "t"))
        s.handle(healthyFrame())
        #expect(s.loomd?.mode == .observed)
        #expect(s.loomd?.lanes == 1)
        #expect(!(s.loomd?.isDegraded ?? true), "fonte viva não desenha faixa")
    }

    @Test func whenSourceFallsLaneDisappearanceIsNamed() {
        let s = FleetStateStore(endpoint: FleetEndpoint(host: "h", scheme: "ws", token: "t"))
        s.handle(healthyFrame())
        s.handle(downFrame())
        #expect(s.lanes.first { $0.sid == "loom-1" } == nil)
        #expect(s.loomd?.mode == .down)
        #expect(s.loomd?.isDegraded == true)
        #expect(s.loomd?.lost == ["loom-1"])
        #expect(s.loomd?.reason.contains("127.0.0.1:4400") == true)
    }

    @Test func storeNamesLostLaneEvenWhenServerOmitsIt() {
        let s = FleetStateStore(endpoint: FleetEndpoint(host: "h", scheme: "ws", token: "t"))
        s.handle(healthyFrame())
        s.handle(downFrame(lost: "[]"))
        #expect(s.loomd?.lost == ["loom-1"], "o cliente viu a lane exata sair; tem que dizer o nome")
    }

    @Test func lostLaneNameSurvivesSubsequentFrames() {
        let s = FleetStateStore(endpoint: FleetEndpoint(host: "h", scheme: "ws", token: "t"))
        s.handle(healthyFrame())
        s.handle(downFrame(lost: "[]"))
        s.handle(downFrame(lost: "[]"))
        #expect(s.loomd?.lost == ["loom-1"])
    }

    @Test func recoveredSourceClearsLostAccusation() {
        let s = FleetStateStore(endpoint: FleetEndpoint(host: "h", scheme: "ws", token: "t"))
        s.handle(healthyFrame())
        s.handle(downFrame(lost: "[]"))
        s.handle(healthyFrame())
        #expect(s.loomd?.lost == [], "a lane voltou; manter a acusação seria mentira")
        #expect(!(s.loomd?.isDegraded ?? true))
    }

    @Test func disappearingScrapedLaneIsNotBlamedOnLoomd() {
        let s = FleetStateStore(endpoint: FleetEndpoint(host: "h", scheme: "ws", token: "t"))
        s.handle(healthyFrame())
        s.handle("""
        {"t":"sessions","sessions":[
          {"sid":"loom-1","title":"loom-1","state":"idle","confidence":"exact","observedAt":2000}
        ],"loomd":{"mode":"stale","observedAt":1000,"readAt":2000,"lanes":1,"lost":[],"error":null}}
        """)
        #expect(s.loomd?.lost == [], "claude-1 é lane raspada; a queda do loomd não a levou")
    }

    @Test func legacyCockpitWithoutLoomdBlockDoesNotInventOutage() {
        let s = store(exactLane: "loom-1")
        #expect(s.loomd == nil)
    }
}
