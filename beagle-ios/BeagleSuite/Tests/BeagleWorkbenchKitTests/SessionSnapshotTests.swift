#if os(macOS)
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import BeagleCore
@testable import BeagleWorkbenchKit

/// RENDERIZA a Sessão em PNG, sem cluster e sem permissão de gravação de tela.
///
///     swift test --filter SessionSnapshotTests && open /tmp/frota-snapshots
@Suite
@MainActor
struct SessionSnapshotTests {

    private static let outDir = "/tmp/frota-snapshots"

    private func render(_ view: some View, width: CGFloat, name: String) throws {
        let r = ImageRenderer(content: view
            .frame(width: width, alignment: .top)
            .environment(\.fleetFlatGlass, true)
            .environment(\.colorScheme, .dark))
        r.scale = 2
        guard let img = r.nsImage, let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            Issue.record("ImageRenderer não produziu PNG para \(name)")
            return
        }
        try FileManager.default.createDirectory(atPath: Self.outDir, withIntermediateDirectories: true)
        let path = "\(Self.outDir)/\(name).png"
        try png.write(to: URL(fileURLWithPath: path))
        print("SNAPSHOT \(path) \(Int(width))w")
    }

    private func snapshot(_ store: SessionStore) -> some View {
        SessionView(store: store).contentView
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BeagleTheme.surface0)
            .environment(\.colorScheme, .dark)
    }

    @Test func headerWithRosterSnapshot() throws {
        let roster = ["loom-1", "codex-4"]

        let withoutSelection = SessionLane.resolvedLane(roster: roster, selectedLane: nil)
        #expect(withoutSelection == "loom-1")
        try render(headerSnapshot(lane: withoutSelection, roster: roster),
                   width: 900, name: "20-sessao-cabecalho-sem-escolha")

        let withSelection = SessionLane.resolvedLane(roster: roster, selectedLane: "codex-4")
        #expect(withSelection == "codex-4")
        try render(headerSnapshot(lane: withSelection, roster: roster),
                   width: 900, name: "21-sessao-cabecalho-escolha-codex-4")

        #expect(withoutSelection != withSelection)

        try render(headerSnapshot(lane: withSelection, roster: [withSelection]),
                   width: 900, name: "22-sessao-cabecalho-lane-escrita")
    }

    private func headerSnapshot(lane: String, roster: [String]) -> some View {
        SessionView(lane: lane, roster: roster).headerView
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BeagleTheme.surface0)
            .environment(\.colorScheme, .dark)
    }

    // MARK: - Measured Turn

    private static let realDiff = """
    diff --git a/alvo.txt b/alvo.txt
    new file mode 100644
    index 0000000000000000000000000000000000000000..c09fc3cf1b3b73ae5210ed9a224034a409287dd4
    --- /dev/null
    +++ b/alvo.txt
    @@ -0,0 +1 @@
    +oi
    """

    private static let longDiff = """
    diff --git a/stdlib/epistemic/knowledge.sio b/stdlib/epistemic/knowledge.sio
    --- a/stdlib/epistemic/knowledge.sio
    +++ b/stdlib/epistemic/knowledge.sio
    @@ -142,9 +142,14 @@ pub fn zero_divisor(a: Knowledge[T], b: Knowledge[T]) -> bool {
    -pub fn zero_divisor(a: Knowledge[T], b: Knowledge[T]) -> bool {
    -    // E175: consumível de fora, e não deveria ser
    -    a.support * b.support == 0
    +fn zero_divisor(a: Knowledge[T], b: Knowledge[T]) -> bool {
    +    // Visibilidade fechada: o divisor de zero é detalhe de implementação da álgebra,
    +    // e exportá-lo fazia o import errado devolver silenciosamente 0.
    +    a.support * b.support == 0
     }
    +
    +pub fn dissociated(a: Knowledge[T], b: Knowledge[T]) -> bool {
    +    zero_divisor(a, b) && a.evidence != b.evidence
    +}
    """

    private nonisolated func secondsAgo(_ seconds: TimeInterval) -> Date {
        Date().addingTimeInterval(-seconds)
    }

    @Test func completeTurnSnapshot() throws {
        let s = SessionStore.fixture(lane: "codex-1", steps: [
            .prompt(id: 1, text: "Arruma o E175 da stdlib: zero_divisor não deveria ser consumível de fora.", at: secondsAgo(180)),
            .message(id: 2, text: "Vou ler os módulos afetados antes de mexer — o E175 costuma vir de visibilidade, não de tipo.", at: secondsAgo(174)),
            .tool(id: 3, name: "Read", detail: "stdlib/epistemic/knowledge.sio", at: secondsAgo(170)),
            .tool(id: 4, name: "Grep", detail: "\"zero_divisor\" — 14 achados em 6 arquivos", at: secondsAgo(168)),
            .diff(id: 5, patch: Self.longDiff, at: secondsAgo(160)),
            .message(id: 6, text: "Fechei a visibilidade e expus `dissociated`, que é o que os call-sites de fora realmente queriam. Os 14 achados viram 2.", at: secondsAgo(150)),
        ])
        try render(snapshot(s), width: 900, name: "10-sessao-turno")
    }

    @Test func approvalRequestSnapshot() throws {
        let s = SessionStore.fixture(lane: "codex-1", steps: [
            .prompt(id: 1, text: "Escreva um arquivo alvo.txt com exatamente a linha `oi`.", at: secondsAgo(40)),
            .message(id: 2, text: "Vou criar o arquivo na raiz do workspace.", at: secondsAgo(35)),
            .diff(id: 3, patch: Self.realDiff, at: secondsAgo(30)),
            .approval(id: 4, kind: .patch, detail: "alvo.txt (novo arquivo, 1 linha)", at: secondsAgo(28)),
        ])
        try render(snapshot(s), width: 900, name: "11-sessao-pedido")
    }

    @Test func acpApprovalWithEmbeddedDiffSnapshot() throws {
        let s = SessionStore.fixture(lane: "claude-4", steps: [
            .prompt(id: 1, text: "Escreva um arquivo alvo.txt com exatamente a linha `oi`.", at: secondsAgo(40)),
            .message(id: 2, text: "Vou criar o arquivo na raiz do workspace.", at: secondsAgo(35)),
            .approval(id: 3, kind: .patch, detail: "alvo.txt (novo arquivo, 1 linha)",
                      diff: Self.realDiff, at: secondsAgo(28)),
        ])
        try render(snapshot(s), width: 900, name: "18-sessao-pedido-acp-diff-embutido")
    }

    @Test func irreversibleCommandSnapshot() throws {
        let s = SessionStore.fixture(lane: "codex-1", steps: [
            .prompt(id: 1, text: "Limpa os artefatos de build da worktree.", at: secondsAgo(20)),
            .approval(id: 2, kind: .command,
                      detail: "rm -rf /workspace/.wt/codex-1/target /workspace/.wt/codex-1/.build",
                      at: secondsAgo(18)),
        ])
        try render(snapshot(s), width: 900, name: "12-sessao-comando")
    }

    @Test func streamingAndFailureSnapshot() throws {
        let s = SessionStore.fixture(lane: "codex-1", steps: [
            .prompt(id: 1, text: "roda o gate da stdlib", at: secondsAgo(60)),
            .failure(id: 2, text: "turn/start failed: thread already has an active writer (-32600)", at: secondsAgo(50)),
            .prompt(id: 3, text: "tenta de novo", at: secondsAgo(20)),
        ], streaming: "Vou retomar a thread e rodar o gate")
        try render(snapshot(s), width: 900, name: "13-sessao-escrevendo")
    }

    @Test func emptyAndNarrowSnapshot() throws {
        try render(snapshot(SessionStore.fixture(lane: "codex-2", steps: [])),
                   width: 900, name: "14-sessao-vazia")
        let populated = SessionStore.fixture(lane: "codex-1", steps: [
            .prompt(id: 1, text: "arruma o E175", at: secondsAgo(30)),
            .diff(id: 2, patch: Self.realDiff, at: secondsAgo(20)),
            .approval(id: 3, kind: .patch, detail: "alvo.txt", at: secondsAgo(18)),
        ])
        try render(snapshot(populated), width: 430, name: "15-sessao-estreita")
    }

    @Test func appIconSnapshots() throws {
        for side in [16, 32, 64, 128, 256, 512, 1024] {
            try render(AppIconArt(isCompact: side <= 32).frame(width: CGFloat(side), height: CGFloat(side)),
                       width: CGFloat(side), name: "icone-\(side)")
        }
        try render(
            HStack(spacing: 18) {
                ForEach([16, 24, 32, 48, 64, 128], id: \.self) { side in
                    AppIconArt(isCompact: side <= 32).frame(width: CGFloat(side), height: CGFloat(side))
                }
            }
            .padding(24)
            .background(Color(white: 0.62)),
            width: 460, name: "icone-contato")
    }

    @Test func twoTurnsSnapshot() throws {
        let s = SessionStore.fixture(lane: "codex-4", steps: [
            .prompt(id: 1, text: "Onde você está e qual o branch?", at: secondsAgo(400)),
            .tool(id: 2, name: "Bash", detail: "pwd && git rev-parse --abbrev-ref HEAD", at: secondsAgo(396)),
            .message(id: 3, text: "Estou em `/workspace/.wt/codex-4`, no branch `lane/codex-4/20260810`.", at: secondsAgo(392)),
            .prompt(id: 4, text: "Agora arruma o E175 da stdlib.", at: secondsAgo(200)),
            .tool(id: 5, name: "Read", detail: "stdlib/epistemic/knowledge.sio", at: secondsAgo(196)),
            .tool(id: 6, name: "Grep", detail: "\"zero_divisor\" — 14 achados", at: secondsAgo(194)),
            .diff(id: 7, patch: Self.longDiff, at: secondsAgo(180)),
            .approval(id: 8, kind: .patch, detail: "stdlib/epistemic/knowledge.sio", at: secondsAgo(178)),
        ])
        try render(snapshot(s), width: 900, name: "16-sessao-dois-turnos")
    }

    @Test func resumedSessionSnapshot() throws {
        let s = SessionStore.fixture(lane: "loom-1", steps: [
            .message(id: 90, text: "Terminei a varredura; 3 arquivos precisam de atenção.", at: secondsAgo(300)),
            .prompt(id: 91, text: "quais?", at: secondsAgo(120)),
            .message(id: 92, text: "knowledge.sio, algebra.sio e o gate de visibilidade.", at: secondsAgo(112)),
        ])
        try render(snapshot(s), width: 900, name: "17-sessao-retomada")
    }
}
#endif
