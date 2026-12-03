#if os(macOS)
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import BeagleCore
@testable import BeagleWorkbenchKit

/// RENDERIZA a Frota em PNG, sem cluster e sem permissão de gravação de tela.
///
///     swift test --filter FleetSnapshotTests
///     open /tmp/frota-snapshots
@Suite
@MainActor
struct FleetSnapshotTests {

    private static let outDir = "/tmp/frota-snapshots"

    private func render(_ view: some View, size: CGSize, name: String) throws {
        _ = size.height  // a altura vem do conteúdo: recortar aqui esconderia o que estoura
        let renderer = ImageRenderer(content: view
            .frame(width: size.width, alignment: .top)
            .environment(\.fleetFlatGlass, true)
            .environment(\.colorScheme, .dark))
        renderer.scale = 2
        guard let img = renderer.nsImage,
              let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            Issue.record("ImageRenderer não produziu PNG para \(name)")
            return
        }
        try FileManager.default.createDirectory(atPath: Self.outDir, withIntermediateDirectories: true)
        let path = "\(Self.outDir)/\(name).png"
        try png.write(to: URL(fileURLWithPath: path))
        print("SNAPSHOT \(path) \(Int(size.width))x\(Int(size.height))")
    }

    /// O que vai para o PNG: o CONTEÚDO da Frota sobre o mesmo chão que a tela usa.
    /// Sem o `ScrollView`, que faz o `ImageRenderer` propor altura infinita e devolver branco.
    private func snapshot(_ fleet: FleetStateStore) -> some View {
        FleetView(fleet: fleet, scrollable: false)
    }

    // MARK: - Measured Fleet

    private static func measuredFleet(now: Date) -> [LaneSnapshot] {
        [
            .init(sid: "codex-1", title: "codex-1", state: .waiting,
                  detail: "Press enter to confirm or esc to cancel",
                  peek: ["› apply_patch stdlib/epistemic/knowledge.sio",
                         "  Press enter to confirm or esc to cancel"],
                  approve: .enterKey, observedAt: now.addingTimeInterval(-8)),
            .init(sid: "codex-2", title: "codex-2", state: .waiting,
                  detail: "Press enter to confirm or esc to cancel",
                  peek: ["› rm -rf /workspace/.wt/codex-2/target",
                         "  Press enter to confirm or esc to cancel"],
                  approve: .enterKey, observedAt: now.addingTimeInterval(-8)),
            .init(sid: "loom-1", title: "loom-1", state: .stuck,
                  detail: "thread anotada não existe mais no store; o próximo turno abre uma nova",
                  peek: [], approve: .answerNeeded,
                  observedAt: now.addingTimeInterval(-3), confidence: .exact, pendingApproval: true),
            .init(sid: "codex-4", title: "codex-4", state: .waiting,
                  detail: "Press enter to confirm or esc to cancel",
                  peek: [], approve: .answerNeeded,
                  observedAt: now.addingTimeInterval(-4), confidence: .exact,
                  pendingApproval: true,
                  diff: """
                  diff --git a/stdlib/epistemic/knowledge.sio b/stdlib/epistemic/knowledge.sio
                  index 1a2b3c4..5d6e7f8 100644
                  --- a/stdlib/epistemic/knowledge.sio
                  +++ b/stdlib/epistemic/knowledge.sio
                  @@ -142,7 +142,9 @@ fn combine(a: Knowledge[T], b: Knowledge[T]) -> Knowledge[T] {
                       let w_a = 1.0 / (a.sigma * a.sigma)
                       let w_b = 1.0 / (b.sigma * b.sigma)
                  -    let mu = (a.mu * w_a + b.mu * w_b) / (w_a + w_b)
                  +    if w_a + w_b == 0.0 { return Knowledge.unknown() }
                  +    let mu = (a.mu * w_a + b.mu * w_b) / (w_a + w_b)
                  +    // GUM 6.2: a variância combinada nunca excede a menor das duas
                       let sigma = sqrt(1.0 / (w_a + w_b))
                       Knowledge { mu, sigma }
                   }
                  """,
                  approvalKind: .patch),
            .init(sid: "claude-4", title: "claude-4", state: .waiting,
                  detail: "rm -rf /workspace/.wt/claude-4/target",
                  peek: [], approve: .answerNeeded,
                  observedAt: now.addingTimeInterval(-5), confidence: .exact,
                  pendingApproval: true,
                  approvalKind: .command),
            .init(sid: "claude-1", title: "claude-1", state: .running,
                  detail: "✻ Effecting… (13m 43s · ↓ 6.6k tokens)",
                  peek: ["● Running 3 shell commands · 1m 45s"],
                  observedAt: now.addingTimeInterval(-9)),
            .init(sid: "claude-2", title: "claude-2", state: .running,
                  detail: "✻ Churned for 2m 1s · 1 shell still running",
                  observedAt: now.addingTimeInterval(-9)),
            .init(sid: "claude-3", title: "claude-3", state: .idle,
                  detail: "❯ e pq vc nao construiu....para de queimar token",
                  atShell: false, observedAt: now.addingTimeInterval(-11)),
            .init(sid: "codex-3", title: "codex-3", state: .running,
                  detail: "• O transporte está implementado, revisado e provado ponta a ponta",
                  observedAt: now.addingTimeInterval(-11)),
            .init(sid: "kimi-cli1", title: "kimi-cli1", state: .idle,
                  detail: "● N-back full (18 subj, 10 epochs/level) running",
                  observedAt: now.addingTimeInterval(-12)),
            .init(sid: "kimi-cli2", title: "kimi-cli2", state: .running,
                  detail: "● I have a picture: compiler has ~30 open bugs — here is the triage",
                  observedAt: now.addingTimeInterval(-12)),
            .init(sid: "grok-cli1", title: "grok-cli1", state: .idle,
                  detail: "❯ /skill-gen", atShell: false, observedAt: now.addingTimeInterval(-13)),
            .init(sid: "grok-cli2", title: "grok-cli2", state: .idle,
                  detail: " research/zd-fiber-antisymmetry-lemma-20260731",
                  atShell: false, observedAt: now.addingTimeInterval(-13)),
            .init(sid: "repo", title: "repo", state: .idle, detail: "< /dev/null",
                  atShell: true, observedAt: now.addingTimeInterval(-14)),
            .init(sid: "t560-beagle", title: "t560-beagle", state: .unknown, detail: "",
                  observedAt: nil),
            .init(sid: "t560-darwin-ops", title: "t560-darwin-ops", state: .unknown, detail: "",
                  observedAt: nil),
            .init(sid: "t560-clops", title: "t560-clops", state: .unknown, detail: "", observedAt: nil),
            .init(sid: "sounio-dev", title: "sounio-dev", state: .unknown, detail: "", observedAt: nil),
        ]
    }

    // MARK: - Snapshots

    @Test func realFleetSnapshot() throws {
        let now = Date()
        let fleet = FleetStateStore.fixture(
            lanes: Self.measuredFleet(now: now),
            loomd: LoomdHealth(mode: .observed, observedAt: now.addingTimeInterval(-998),
                               readAt: now, lanes: 1, everObserved: true))
        try render(snapshot(fleet), size: CGSize(width: 1180, height: 900), name: "01-frota-mac")
        try render(snapshot(fleet), size: CGSize(width: 430, height: 932), name: "02-frota-estreita")
    }

    @Test func calmSnapshot() throws {
        let now = Date()
        let calmLanes = Self.measuredFleet(now: now).filter { !$0.needsOperator }
        let fleet = FleetStateStore.fixture(
            lanes: calmLanes,
            loomd: LoomdHealth(mode: .observed, readAt: now, lanes: 1, everObserved: true))
        try render(snapshot(fleet), size: CGSize(width: 1180, height: 900), name: "03-frota-calma")
    }

    @Test func degradedSnapshot() throws {
        let now = Date()
        var lanes = Self.measuredFleet(now: now.addingTimeInterval(-300))
        lanes.append(.init(sid: "grok-cli3", title: "grok-cli3", state: .exited,
                           detail: "sessão não existe no tmux", observedAt: now))
        let fleet = FleetStateStore.fixture(
            lanes: lanes,
            loomd: LoomdHealth(mode: .down, readAt: now, lanes: 0, lost: ["loom-1"],
                               error: "connection refused", everObserved: true),
            link: .reconnecting, lastFrameAt: now.addingTimeInterval(-300))
        try render(snapshot(fleet), size: CGSize(width: 1180, height: 900), name: "04-frota-degradada")
    }

    @Test func symbolsResolve() throws {
        let symbolNames = ["return", "escape", "macwindow", "xmark", "xmark.circle",
                           "stop.circle", "arrow.branch", "arrow.triangle.branch",
                           "terminal", "rectangle.on.rectangle", "arrow.up.forward.app",
                           "text.bubble", "chevron.right"]
        try render(
            VStack(alignment: .leading, spacing: 6) {
                ForEach(symbolNames, id: \.self) { name in
                    HStack(spacing: 10) {
                        Image(systemName: name).frame(width: 22)
                        Text(name).font(.system(size: 11, design: .monospaced))
                    }.foregroundStyle(.white)
                }
            }.padding(16).background(Color.black),
            size: CGSize(width: 320, height: 300), name: "05-simbolos")
    }
}
#endif
