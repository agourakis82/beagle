import Foundation
import Testing
@testable import BeagleCore

/// Fleet board rules ported from checks run against the live broker.
@Suite
struct LaneStateTests {
    private let lanes = [
        LaneSnapshot(sid: "repo", title: "repo", state: .idle),
        LaneSnapshot(sid: "codex-1", title: "codex-1", state: .running),
        LaneSnapshot(sid: "kimi-cli1", title: "kimi-cli1", state: .waiting,
                     detail: "A pergunta: quer que eu rode o pré-registro?",
                     approve: .answerNeeded, observedAt: Date(timeIntervalSince1970: 100)),
        LaneSnapshot(sid: "claude-2", title: "claude-2", state: .stuck),
        LaneSnapshot(sid: "claude-1", title: "claude-1", state: .waiting,
                     detail: "Do you want to proceed?",
                     approve: .enterKey, observedAt: Date(timeIntervalSince1970: 50)),
        LaneSnapshot(sid: "grok-cli1", title: "grok-cli1", state: .unknown),
    ]

    @Test func shelfHoldsOnlyLanesBlockedOnTheOperator() {
        #expect(FleetBoard.shelf(lanes).map(\.sid) == ["claude-1", "kimi-cli1", "claude-2"])
        #expect(FleetBoard.rest(lanes).map(\.sid) == ["codex-1", "repo", "grok-cli1"])
        #expect(!FleetBoard.rest(lanes).contains { $0.needsOperator })
    }

    @Test func oneTapApprovalNeverAnswersAnOpenQuestion() {
        #expect(FleetBoard.oldestApprovable(lanes)?.sid == "claude-1")
        #expect(FleetBoard.oldestApprovable([lanes[2]]) == nil)
        #expect(ApproveAffordance.answerNeeded.injection == nil)
        #expect(ApproveAffordance.enterKey.injection == "\r")
        #expect(ApproveAffordance.yKey.injection == "y\n")
    }

    @Test func decodesALoomSessionsEntry() {
        let s = LaneSnapshot(loom: [
            "sid": "kimi-cli1", "title": "kimi-cli1", "state": "waiting",
            "detail": "A pergunta: quer que eu baixe LEMON/MODMA?",
            "peek": ["• H2: σ_min correlaciona", "A pergunta: ..."],
            "approveKey": NSNull(), "observedAt": 1_700_000_000_000.0,
        ])
        #expect(s?.state == .waiting)
        #expect(s?.family == .kimi)
        #expect(s?.peek.count == 2)
        #expect(s?.approve == .answerNeeded)
        #expect(s?.observedAt != nil)
    }

    @Test func unobservedLaneIsUnknownAndStaleNeverAComfortableIdle() {
        let thin = LaneSnapshot(loom: ["sid": "codex-3"])
        #expect(thin?.state == .unknown, "a board that guesses idle teaches distrust")
        #expect(thin?.observedAt == nil)
        #expect(thin?.isStale() == true)
        #expect(LaneSnapshot(loom: ["state": "running"]) == nil, "no sid = not a lane")
        #expect(LaneSnapshot(loom: ["sid": "x", "state": "vibing"])?.state == .unknown)
    }

    @Test func stalenessWindow() {
        #expect(!LaneSnapshot(sid: "a", title: "a", state: .running, observedAt: Date()).isStale())
        #expect(LaneSnapshot(sid: "b", title: "b", state: .running,
                             observedAt: Date().addingTimeInterval(-120)).isStale())
    }
}

/// Acting on a lane when Fleet offers interactive affordances.
@Suite
struct LaneActionTests {

    @Test func affordanceMapsToNamedKeyAndNeverInventsOneForOpenQuestion() {
        #expect(ApproveAffordance.enterKey.key == .enter)
        #expect(ApproveAffordance.yKey.key == .y)
        #expect(ApproveAffordance.answerNeeded.key == nil)
    }

    @Test func absentLaneIsNotJustAnotherExitedOne() {
        let absent = LaneSnapshot(sid: "grok-cli1", title: "grok-cli1", state: .exited,
                                  detail: "sessão não existe no tmux")
        #expect(absent.isAbsent)
        #expect(absent.presenceLabel == "ausente")
        #expect(!absent.isIsolatable, "there is nothing there to move")

        let ended = LaneSnapshot(sid: "codex-1", title: "codex-1", state: .exited,
                                 detail: "Goal achieved (2h 46m)", atShell: true)
        #expect(!ended.isAbsent)
        #expect(ended.presenceLabel == "encerrado")
        #expect(ended.isIsolatable)
    }

    @Test func onlyLaneAtRestAndAtAShellOffersIsolation() {
        for state in [LaneState.running, .waiting, .stuck, .unknown] {
            #expect(!LaneSnapshot(sid: "claude-1", title: "c", state: state, atShell: true).isIsolatable,
                    "\(state) must not offer isolation")
        }
        #expect(!LaneSnapshot(sid: "codex-1", title: "codex-1", state: .idle, atShell: false).isIsolatable)
        #expect(LaneSnapshot(sid: "repo", title: "repo", state: .idle, atShell: true).isIsolatable)
    }

    @Test func absentAtShellFieldIsReadAsNotAShell() {
        let lane = LaneSnapshot(loom: ["sid": "repo", "state": "idle"])
        #expect(lane?.atShell == false)
        #expect(LaneSnapshot(loom: ["sid": "repo", "state": "idle", "atShell": true])?.atShell == true)
    }

    @Test func absentConfidenceFieldIsReadAsInferred() {
        let silent = LaneSnapshot(loom: ["sid": "repo", "state": "idle"])
        #expect(silent?.confidence == .inferred)
        #expect(silent?.confidenceLabel == "lido da tela")
        #expect(
            LaneSnapshot(loom: ["sid": "repo", "state": "idle", "confidence": "provavelmente"])?
                .confidence == .inferred
        )
        #expect(LaneSnapshot(sid: "repo", title: "repo", state: .idle).confidence == .inferred)
    }

    @Test func laneWithoutTmuxSessionDoesNotOfferTerminal() {
        let loomdLane = LaneSnapshot(sid: "loom-1", title: "loom-1", state: .waiting)
        #expect(!loomdLane.hasTerminal)
        #expect(!loomdLane.noTerminalReason.isEmpty, "o lugar do botão não pode ficar mudo")
        #expect(LaneSnapshot(sid: "claude-1", title: "claude-1", state: .idle).hasTerminal)
        #expect(LaneSnapshot(sid: "repo", title: "repo", state: .idle).hasTerminal)
    }

    @Test func exactOnlyWhenFrameDeclaresIt() {
        let measured = LaneSnapshot(loom: ["sid": "loom-1", "state": "waiting", "confidence": "exact"])
        #expect(measured?.confidence == .exact)
        #expect(measured?.confidenceLabel == "medido no protocolo")
        #expect(Confidence.exact.glyph != Confidence.inferred.glyph)
    }

    @Test func keyRequestCarriesTokenInHeaderAndKeyInBody() throws {
        let ep = FleetEndpoint(host: "cockpit.example", scheme: "wss", token: "sekret")
        let req = try #require(ep.laneKeyRequest(sid: "codex-2", key: .y))
        #expect(req.httpMethod == "POST")
        #expect(req.url?.absoluteString == "https://cockpit.example/api/mobile/v1/lanes/codex-2/key")
        #expect(!(req.url?.absoluteString.contains("sekret") ?? true))
        #expect(req.value(forHTTPHeaderField: "x-cockpit-token") == "sekret")
        let body = String(decoding: try #require(req.httpBody), as: UTF8.self)
        #expect(body.contains("\"key\":\"y\""), "got \(body)")
    }

    @Test func unknownLaneNeverGetsARequestBuiltForIt() {
        let ep = FleetEndpoint(host: "cockpit.example", scheme: "wss", token: "t")
        #expect(ep.laneKeyRequest(sid: "evil; rm -rf", key: .y) == nil)
        #expect(ep.laneIsolateRequest(sid: "not-a-lane") == nil)
        #expect(ep.laneIsolateRequest(sid: "codex-1") != nil)
    }
}

/// RPC approval for protocol-managed `loomd` lanes.
@Suite
struct RPCApprovalTests {

    @Test func diffDecodesFromSessionsJSON() throws {
        let patch = "diff --git a/alvo.txt b/alvo.txt\n@@ -0,0 +1 @@\n+oi\n"
        let s = try #require(LaneSnapshot(loom: [
            "sid": "loom-1", "title": "loom-1", "state": "waiting",
            "detail": "Press enter to confirm or esc to cancel",
            "diff": patch, "approvalKind": "patch",
            "confidence": "exact", "observedAt": 1_700_000_000_000.0,
        ]))
        #expect(s.diff == patch, "o patch INTEIRO, para a tela poder desenhá-lo")
        #expect(s.approvalKind == .patch)
    }

    @Test func missingNullOrEmptyDiffDegradesToNil() {
        #expect(LaneSnapshot(loom: ["sid": "a", "state": "waiting"])?.diff == nil)
        #expect(LaneSnapshot(loom: ["sid": "a", "state": "waiting", "diff": NSNull()])?.diff == nil)
        #expect(LaneSnapshot(loom: ["sid": "a", "state": "waiting", "diff": ""])?.diff == nil)
    }

    @Test func missingOrUnknownApprovalKindDegradesToNil() {
        #expect(LaneSnapshot(loom: ["sid": "a", "state": "waiting"])?.approvalKind == nil)
        #expect(LaneSnapshot(loom: ["sid": "a", "state": "waiting",
                                    "approvalKind": "detonar"])?.approvalKind == nil)
        #expect(LaneSnapshot(loom: ["sid": "a", "state": "waiting",
                                    "approvalKind": "command"])?.approvalKind == .command)
    }

    @Test func typedPendingApprovalDecodesAndAbsenceStaysFalse() {
        let withApproval = LaneSnapshot(loom: ["sid": "loom-1", "state": "waiting",
                                               "pendingApproval": ["7", "item/fileChange/requestApproval"]])
        #expect(withApproval?.pendingApproval == true)
        #expect(withApproval?.approve.key == nil, "lane do loomd NÃO tem tecla — é RPC")
        #expect(LaneSnapshot(loom: ["sid": "loom-1", "state": "waiting"])?.pendingApproval == false)
        #expect(LaneSnapshot(loom: ["sid": "l", "state": "waiting",
                                    "pendingApproval": NSNull()])?.pendingApproval == false)
    }

    @Test func approvalTransportFollowsLaneCapabilityAndPrioritizesRPC() {
        let loomdLane = LaneSnapshot(sid: "loom-1", title: "loom-1", state: .waiting, pendingApproval: true)
        #expect(FleetStateStore.approveTransport(for: loomdLane) == .rpc,
                "pendência tipada NÃO pode virar tecla nem folha de texto")

        let terminalLane = LaneSnapshot(sid: "codex-2", title: "codex-2", state: .waiting, approve: .enterKey)
        #expect(FleetStateStore.approveTransport(for: terminalLane) == .key(.enter))

        let openQuestion = LaneSnapshot(sid: "kimi-cli1", title: "kimi-cli1", state: .waiting, approve: .answerNeeded)
        #expect(FleetStateStore.approveTransport(for: openQuestion) == .answer,
                "pergunta que pede frase nunca ganha botão de um toque")

        let both = LaneSnapshot(sid: "loom-1", title: "loom-1", state: .waiting,
                                approve: .yKey, pendingApproval: true)
        #expect(FleetStateStore.approveTransport(for: both) == .rpc)
    }

    @Test func approveRouteSendsTokenInHeaderAndRejectsHostileSid() throws {
        let ep = FleetEndpoint(host: "cockpit.example", scheme: "wss", token: "sekret")
        let req = try #require(ep.laneApproveRequest(sid: "loom-1"))
        #expect(req.httpMethod == "POST")
        #expect(req.url?.absoluteString == "https://cockpit.example/api/mobile/v1/lanes/loom-1/approve")
        #expect(!(req.url?.absoluteString.contains("sekret") ?? true))
        #expect(req.value(forHTTPHeaderField: "x-cockpit-token") == "sekret")
        #expect(ep.laneApproveRequest(sid: "../../etc") == nil)
        #expect(ep.laneApproveRequest(sid: "loom 1") == nil)
        #expect(ep.laneApproveRequest(sid: "") == nil)
    }
}
