import Foundation
import Testing
@testable import BeagleCore

/// Wire contract detector ensuring every stored property on `LaneSnapshot` is decoded and preserved across patches.
@Suite
@MainActor
struct LaneWireContractTests {

    private var completeFrame: [String: Any] {
        [
            "sid": "loom-1",
            "title": "loom-1 · madaros",
            "state": "waiting",
            "detail": "posso escrever em src/main.rs?",
            "peek": ["● lowering the IR", "› aguardando"],
            "approveKey": "enter",
            "atShell": true,
            "observedAt": 1_786_536_000_000.0,
            "confidence": "exact",
            "pendingApproval": ["id": "7", "method": "item/fileChange/requestApproval"],
            "aceita": "redireciona",
            "usd": 12.35,
            "diff": "--- a/src/main.rs\n+++ b/src/main.rs\n-velho\n+novo",
            "approvalKind": "patch",
            "loomdKind": "agent_message",
            "ausente": true,
        ]
    }

    private func isEmptyValue(_ v: Any) -> Bool {
        let m = Mirror(reflecting: v)
        if m.displayStyle == .optional { return m.children.isEmpty }
        if let s = v as? String { return s.isEmpty }
        if let a = v as? [String] { return a.isEmpty }
        if let b = v as? Bool { return b == false }
        if let d = v as? Double { return d == 0 }
        if let st = v as? LaneState { return st == .unknown }
        return false
    }

    @Test func everyLaneSnapshotPropertyIsPopulatedByCompleteFrame() throws {
        let l = try #require(LaneSnapshot(loom: completeFrame), "o frame completo tem de decodificar")
        let unread = Mirror(reflecting: l).children
            .compactMap { $0.label }
            .filter { label in
                guard let child = Mirror(reflecting: l).children.first(where: { $0.label == label })
                else { return false }
                return isEmptyValue(child.value)
            }
        #expect(
            unread.isEmpty,
            "estas propriedades ficaram no valor vazio com um frame COMPLETO no fio: \(unread)"
        )
        #expect(l.confidence == .exact, "procedência tem de vir do fio, não de default")
        #expect(l.approve != ApproveAffordance(approveKey: nil), "approveKey foi lido?")
    }

    @Test func silentStatePatchPreservesEveryField() throws {
        let c = FleetStateStore()
        let jsonData = try JSONSerialization.data(withJSONObject: ["t": "sessions", "sessions": [completeFrame]])
        let jsonString = try #require(String(data: jsonData, encoding: .utf8))
        c.handle(jsonString)
        let original = try #require(c.lanes.first, "o quadro cheio tem de popular")

        c.handle(#"{"t":"state","sid":"loom-1","state":"waiting"}"#)

        #expect(
            c.lanes.first == original,
            "um patch que não fala de um campo não pode apagá-lo."
        )
    }

    @Test func explicitNullDegradesInsteadOfPreserving() throws {
        let c = FleetStateStore()
        let jsonData = try JSONSerialization.data(withJSONObject: ["t": "sessions", "sessions": [completeFrame]])
        let jsonString = try #require(String(data: jsonData, encoding: .utf8))
        c.handle(jsonString)
        #expect(c.lanes.first?.acceptedCapability == .redirect)

        c.handle(#"{"t":"state","sid":"loom-1","state":"waiting","aceita":null,"loomdKind":null}"#)
        #expect(c.lanes.first?.acceptedCapability == nil, "`null` é o servidor dizendo que não sabe mais")
        #expect(c.lanes.first?.loomdKind == nil, "idem — a evidência volta a ser leitura de máquina")
        #expect(c.lanes.first?.usd == 12.35, "mas `usd` é fato do passado: continua lá")
    }

    @Test func declaredAbsenceFieldOverridesProseFallback() throws {
        let prose = "sessão não existe no tmux"

        let legacy = try #require(LaneSnapshot(loom: ["sid": "grok-cli2", "state": "exited", "detail": prose]))
        #expect(legacy.declaredAbsent == nil)
        #expect(legacy.isAbsent, "sem o campo, a prosa é a única fonte que resta")

        let explicitTrue = try #require(LaneSnapshot(loom: ["sid": "grok-cli2", "state": "exited", "detail": "", "ausente": true]))
        #expect(explicitTrue.isAbsent, "declarado basta — nenhuma frase precisa ser reconhecida")

        let contradicted = try #require(LaneSnapshot(loom: ["sid": "grok-cli2", "state": "exited", "detail": prose, "ausente": false]))
        #expect(
            !contradicted.isAbsent,
            "o servidor disse que a lane EXISTE; a frase é para o operador ler, não para a tela contradizer o servidor."
        )
    }
}
