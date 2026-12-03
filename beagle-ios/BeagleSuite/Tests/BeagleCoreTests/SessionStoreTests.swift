import Foundation
import Testing
@testable import BeagleCore

/// Pure reducer and presentation tests for `SessionStore`.
@Suite
struct SessionStoreTests {

    private func ev(_ seq: Int, _ kind: String, text: String? = nil, diff: String? = nil,
                    tool: String? = nil, approval: SessionStep.ApprovalKind? = nil) -> LoomTurnEvent {
        var o: [String: Any] = ["seq": seq, "ts_ms": 1_786_000_000_000.0 + Double(seq) * 1000,
                                "lane": "codex-4", "kind": kind]
        if let text { o["text"] = text }
        if let diff { o["diff"] = diff }
        if let tool { o["tool"] = tool }
        if let approval { o["approval_kind"] = approval.rawValue }
        let data = try! JSONSerialization.data(withJSONObject: o)
        return try! JSONDecoder().decode(LoomTurnEvent.self, from: data)
    }

    private func page(_ events: [LoomTurnEvent], since: Int = 0, cursor: Int? = nil,
                      streaming: String? = nil, turnRunning: Bool? = nil) -> SessionStore.Page {
        let c = cursor ?? (events.map(\.seq).max() ?? since)
        var o: [String: Any] = ["lane": "codex-4", "since": since, "cursor": c,
                                "events": events.map { e -> [String: Any] in
                                    var d: [String: Any] = ["seq": e.seq, "ts_ms": e.tsMs,
                                                            "lane": e.lane, "kind": e.kind]
                                    if let t = e.text { d["text"] = t }
                                    if let d2 = e.diff { d["diff"] = d2 }
                                    if let t = e.tool { d["tool"] = t }
                                    if let a = e.approvalKind { d["approval_kind"] = a.rawValue }
                                    return d
                                }]
        if let streaming { o["streaming"] = streaming }
        if let turnRunning { o["turnRunning"] = turnRunning }
        let data = try! JSONSerialization.data(withJSONObject: o)
        return try! JSONDecoder().decode(SessionStore.Page.self, from: data)
    }

    // MARK: - Event mapping

    @Test @MainActor
    func deltaAndLifecycleEventsNeverBecomeSteps() {
        #expect(SessionStore.step(from: ev(1, "delta", text: "Vou")) == nil)
        for lifecycle in ["turn_started", "turn_ended", "session_started", "session_ended",
                          "idle", "approval_answered", "unknown"] {
            #expect(SessionStore.step(from: ev(2, lifecycle)) == nil,
                    "\(lifecycle) é ciclo de vida, não conteúdo nem decisão")
        }
    }

    @Test @MainActor
    func emptyDiffDoesNotBecomeStep() {
        #expect(SessionStore.step(from: ev(1, "diff_proposed")) == nil)
        #expect(SessionStore.step(from: ev(2, "diff_proposed", diff: "")) == nil)
        #expect(SessionStore.step(from: ev(3, "diff_proposed", diff: "--- a\n+++ b\n")) != nil)
    }

    @Test @MainActor
    func errorWithoutDescriptionStillProducesNonEmptyFailureStep() {
        guard case .failure(_, let t, _)? = SessionStore.step(from: ev(1, "error")) else {
            Issue.record("erro deveria virar passo")
            return
        }
        #expect(!t.isEmpty)
    }

    @Test @MainActor
    func approvalWithoutKindFallsBackToOther() {
        guard case .approval(_, let k, _, _, _)? = SessionStore.step(from: ev(1, "awaiting_approval")) else {
            Issue.record("aprovação deveria virar passo")
            return
        }
        #expect(k == .other)
        #expect(!k.reversible, "sem saber o tipo, não prometa reversibilidade")
    }

    @Test @MainActor
    func awaitingApprovalCarriesEmbeddedDiffWhenPresent() {
        let e = ev(1, "awaiting_approval", text: "aplicar mudança em alvo.txt",
                   diff: "--- a/alvo.txt\n+++ b/alvo.txt\n-velho\n+novo", approval: .patch)
        guard case .approval(_, let k, let detail, let diff, _)? = SessionStore.step(from: e) else {
            Issue.record("aprovação com diff deveria virar passo")
            return
        }
        #expect(k == .patch)
        #expect(detail == "aplicar mudança em alvo.txt")
        #expect(diff == "--- a/alvo.txt\n+++ b/alvo.txt\n-velho\n+novo",
                "sem isto, o operador aprova uma mudança que nunca viu")
    }

    @Test @MainActor
    func awaitingApprovalWithoutEmbeddedDiffLeavesDiffNil() {
        let e = ev(1, "awaiting_approval", text: "aplicar", approval: .patch)
        guard case .approval(_, _, _, let diff, _)? = SessionStore.step(from: e) else {
            Issue.record("aprovação deveria virar passo")
            return
        }
        #expect(diff == nil, "sem diff no evento, o passo não inventa um")
    }

    // MARK: - Cursor and deduplication

    @Test @MainActor
    func repeatedEventDoesNotDuplicateStep() {
        let s = SessionStore(lane: "codex-4")
        let p = page([ev(1, "user_prompt", text: "oi"), ev(2, "agent_message", text: "olá")])
        s.apply(p)
        s.apply(p)
        #expect(s.steps.count == 2)
    }

    @Test @MainActor
    func cursorNeverMovesBackwards() {
        let s = SessionStore(lane: "codex-4")
        s.apply(page([ev(10, "agent_message", text: "dez")], cursor: 10))
        #expect(s.cursor == 10)
        s.apply(page([], since: 3, cursor: 3))
        #expect(s.cursor == 10, "uma página velha não pode fazer o cliente reler o diário")
        s.apply(page([ev(11, "agent_message", text: "onze")], cursor: 11))
        #expect(s.cursor == 11)
        #expect(s.steps.count == 2)
    }

    @Test @MainActor
    func activeTurnFollowsExplicitServerFlagRatherThanStreamingText() {
        let s = SessionStore(lane: "codex-4")
        s.apply(page([], turnRunning: true))
        #expect(s.isTurnActive, "sem parcial nenhum, o servidor disse que há turno")
        s.apply(page([], turnRunning: false))
        #expect(!s.isTurnActive)
    }

    @Test @MainActor
    func streamingClearsWhenServerStopsSendingIt() {
        let s = SessionStore(lane: "codex-4")
        s.apply(page([], streaming: "Vou ler os"))
        #expect(s.streaming == "Vou ler os")
        s.apply(page([ev(5, "agent_message", text: "Vou ler os módulos.")]))
        #expect(s.streaming == nil, "a mensagem completa chegou; o parcial não pode ficar embaixo")
        #expect(s.steps.count == 1)
    }

    // MARK: - Turn grouping

    @Test @MainActor
    func groupsOneTurnPerPrompt() {
        let steps = [
            SessionStep.prompt(id: 1, text: "a", at: .init()),
            .message(id: 2, text: "ra", at: .init()),
            .prompt(id: 3, text: "b", at: .init()),
            .tool(id: 4, name: "Read", detail: "x", at: .init()),
            .message(id: 5, text: "rb", at: .init()),
        ]
        let t = SessionTurn.group(steps)
        #expect(t.count == 2)
        #expect(t[0].prompt == "a")
        #expect(t[1].prompt == "b")
        #expect(t[1].steps.count == 3)
        #expect(t[0].id == 1, "o id é o seq do primeiro passo — estável, então a lista não reordena")
    }

    @Test @MainActor
    func stepsBeforeFirstPromptFormResumedTurnWithoutPrompt() {
        let t = SessionTurn.group([
            .message(id: 90, text: "terminei a varredura", at: .init()),
            .prompt(id: 91, text: "quais?", at: .init()),
            .message(id: 92, text: "três", at: .init()),
        ])
        #expect(t.count == 2)
        #expect(t[0].prompt == nil, "o primeiro bloco não tem pedido, e a tela precisa poder dizer isso")
        #expect(t[0].steps.count == 1)
        #expect(t[1].prompt == "quais?")
    }

    @Test @MainActor
    func turnKnowsWhetherItHasDiffAndRequiresApproval() {
        let t = SessionTurn.group([
            .prompt(id: 1, text: "arruma", at: .init()),
            .diff(id: 2, patch: "--- a\n+++ b\n", at: .init()),
            .approval(id: 3, kind: .patch, detail: "x", at: .init()),
        ])[0]
        #expect(t.hasDiff)
        #expect(t.requiresApproval)

        let simple = SessionTurn.group([.prompt(id: 1, text: "oi", at: .init())])[0]
        #expect(!simple.hasDiff)
        #expect(!simple.requiresApproval)
    }

    @Test @MainActor
    func durationIsOmittedForActiveTurn() throws {
        let t = SessionTurn.group([
            .prompt(id: 1, text: "oi", at: Date(timeIntervalSince1970: 1000)),
            .message(id: 2, text: "olá", at: Date(timeIntervalSince1970: 1042)),
        ])[0]
        #expect(t.duration(completed: false) == nil)
        let duration = try #require(t.duration(completed: true))
        #expect(abs(duration - 42) <= 0.001)
    }

    // MARK: - Live roster

    @Test @MainActor
    func liveRosterComesFromServerButFallsBackToSeedWhenEmptyOrDown() {
        let c = FleetStateStore.fixture(lanes: [], loomd: LoomdHealth(
            mode: .observed, lanes: 2, roster: ["codex-4", "loom-1"], everObserved: true))
        #expect(c.loomdRoster == ["codex-4", "loom-1"], "observado: manda o servidor")

        let down = FleetStateStore.fixture(lanes: [], loomd: LoomdHealth(
            mode: .down, lanes: 0, roster: [], error: "connection refused", everObserved: true))
        #expect(down.loomdRoster == FleetEndpoint.loomdLanes,
                "fonte caída: cai na semente em vez de esvaziar")

        let emptyObserved = FleetStateStore.fixture(lanes: [], loomd: LoomdHealth(
            mode: .observed, lanes: 0, roster: [], everObserved: true))
        #expect(emptyObserved.loomdRoster == FleetEndpoint.loomdLanes,
                "observado mas vazio também cai na semente — nunca uma lista vazia")
    }

    // MARK: - Card approval model

    private func waitingLane(detail: String = "Press enter to confirm or esc to cancel",
                             diff: String? = nil,
                             kind: SessionStep.ApprovalKind? = nil) -> LaneSnapshot {
        LaneSnapshot(sid: "loom-1", title: "loom-1", state: .waiting, detail: detail,
                     confidence: .exact, pendingApproval: true, diff: diff, approvalKind: kind)
    }

    @Test func cardApprovalShowsDiffWhenPresent() {
        let patch = "diff --git a/x b/x\n@@ -0,0 +1 @@\n+oi\n"
        let model = SessionStore.cardApprovalModel(waitingLane(diff: patch, kind: .patch))
        #expect(model.evidence == .diff(patch))
        #expect(!model.isEmpty)
    }

    @Test func cardApprovalShowsDetailTextWhenDiffIsAbsent() {
        let model = SessionStore.cardApprovalModel(waitingLane(detail: "rm -rf target", kind: .command))
        #expect(model.evidence == .text("rm -rf target"))
    }

    @Test func cardApprovalWithoutDiffOrDetailIsEmpty() {
        let model = SessionStore.cardApprovalModel(waitingLane(detail: ""))
        #expect(model.evidence == .none)
        #expect(model.title == nil, "sem tipo declarado não se afirma natureza nenhuma")
        #expect(model.isEmpty)
    }

    @Test func distinctApprovalKindsProduceDistinctTitlesAndReversibility() throws {
        let sameDetail = "Press enter to confirm or esc to cancel"
        let a = SessionStore.cardApprovalModel(waitingLane(detail: sameDetail, kind: .patch))
        let b = SessionStore.cardApprovalModel(waitingLane(detail: sameDetail, kind: .command))
        let titleA = try #require(a.title)
        let titleB = try #require(b.title)
        #expect(titleA != titleB, "dois pedidos opostos não podem ler igual")
        #expect(titleA.contains(SessionStep.ApprovalKind.patch.label))
        #expect(titleB.contains(SessionStep.ApprovalKind.command.label))
        #expect(a.isReversible == true)
        #expect(b.isReversible == false)
    }

    @Test func undeclaredKindOmitsTitleWhileKeepingTextEvidence() {
        let model = SessionStore.cardApprovalModel(waitingLane(detail: "algo aconteceu"))
        #expect(model.title == nil)
        #expect(model.isReversible == nil)
        #expect(model.evidence == .text("algo aconteceu"))
    }
}
