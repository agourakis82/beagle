#if os(iOS) || os(macOS)
import SwiftUI
import BeagleCore
#if canImport(UIKit)
import UIKit
#endif

// FLEET — the Mission Control hero screen.
//
// It answers exactly one question: **who needs you?** A lane blocked on the operator does not
// wait its turn in a list — it RISES onto the shelf, tints, and materializes its own Approve
// control. Everything else stays calm and quiet below.

public struct FleetView: View {
    @State private var fleet: FleetStateStore
    @State private var coord = CoordStore()
    @State private var answering: LaneSnapshot?
    @State private var answerText: String = ""
    /// The lane whose one-touch action is in flight.
    @State private var acting: String?
    /// The last refusal or failure, kept next to the lane it belongs to.
    @State private var actionNote: ActionNote?

    private struct ActionNote: Equatable {
        let sid: String
        let message: String
    }
    @Environment(\.scenePhase) private var scenePhase

    /// Opening a lane's full terminal is the caller's business (it owns navigation).
    private let onOpenLane: (String) -> Void

    public init(fleet: FleetStateStore? = nil, onOpenLane: @escaping (String) -> Void = { _ in }) {
        self.init(fleet: fleet, scrollable: true, onOpenLane: onOpenLane)
    }

    init(fleet: FleetStateStore? = nil, scrollable: Bool, onOpenLane: @escaping (String) -> Void = { _ in }) {
        isInjected = fleet != nil
        self.scrollable = scrollable
        _fleet = State(initialValue: fleet ?? FleetStateStore())
        self.onOpenLane = onOpenLane
    }

    private let scrollable: Bool

    /// Whether `fleet` was injected externally (owner connects) vs created locally (we connect).
    private let isInjected: Bool

    // MARK: - Canvas

    /// The inert ground the glass refracts. Dusk, so a lit lamp reads as light.
    private static let canvas = Color(red: 0.043, green: 0.055, blue: 0.086)

    /// Content separated from `ScrollView` so `ImageRenderer` can rasterize it directly.
    var contentView: some View {
        VStack(alignment: .leading, spacing: 22) {
            if !coord.state.hazards.isEmpty || !coord.state.conflicts.isEmpty { coordSection }
            if let health = fleet.loomd, health.isDegraded { loomdBand(health) }
            if !fleet.shelf.isEmpty { shelfSection }
            restSection
            linkFooter
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 18)
    }

    public var body: some View {
        Group {
            if scrollable {
                ScrollView { contentView }
            } else {
                contentView
            }
        }
        .background(Self.canvas.ignoresSafeArea())
        .navigationTitle("Frota")
        .onAppear {
            guard scrollable else { return }
            if !isInjected { fleet.connect() }
            coord.start()
        }
        .onDisappear { coord.stop() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            if !isInjected { fleet.connect() }
            fleet.refresh()
            Task { await coord.refresh() }
        }
        .background(approveShortcut)
        .sheet(item: $answering) { lane in answerSheet(lane) }
    }

    // MARK: - Coordination: what is about to ruin whose work

    private var coordSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(coord.state.hazards) { tree in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.2").foregroundStyle(.orange)
                        Text("\(tree.lanes.count) lanes na mesma árvore")
                            .font(.system(.subheadline, weight: .semibold)).foregroundStyle(.white)
                        Spacer()
                        if coord.state.isStale {
                            Text("leitura antiga").font(.caption2).foregroundStyle(.orange)
                        }
                    }
                    Text("Uma edição de qualquer uma pode ser sobrescrita pelas outras — sem conflito de git para avisar.")
                        .font(.caption).foregroundStyle(.white.opacity(0.75))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tree.cwd)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.6))
                        if !tree.branch.isEmpty {
                            Text(tree.branch)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.45))
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Text(tree.lanes.joined(separator: " · "))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.32)))
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fleetGlass(tint: .orange.opacity(0.6), frosted: false)
            }

            ForEach(coord.state.conflicts) { c in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(.red)
                        Text(c.lanes.joined(separator: " ↔ "))
                            .font(.system(.subheadline, weight: .semibold)).foregroundStyle(.white)
                        Spacer()
                    }
                    ForEach(Array(c.overlaps.enumerated()), id: \.offset) { _, path in
                        Text(path)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    ForEach(Array(c.notes.enumerated()), id: \.offset) { _, note in
                        Text("“\(note)”")
                            .font(.system(.caption, design: .serif))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fleetGlass(tint: .red.opacity(0.55), frosted: false)
            }
        }
    }

    // MARK: - Measured source degradation

    @ViewBuilder
    private func loomdBand(_ health: LoomdHealth) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: loomdSymbol(health))
                    .foregroundStyle(loomdTint(health))
                Text("Fonte medida \(health.modeLabel)")
                    .font(.system(.subheadline, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                if let at = health.observedAt {
                    Text(at, style: .relative)
                        .font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.45))
                }
            }
            Text(health.reason)
                .font(.caption).foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
            if let lostSentence = health.lostSentence {
                Text(lostSentence)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.32)))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fleetGlass(tint: loomdTint(health).opacity(0.55), frosted: false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(health.headline)
    }

    private func loomdTint(_ health: LoomdHealth) -> Color {
        switch health.mode {
        case .down, .stale:          return .orange
        case .absent, .unknown:      return BeagleTheme.truthDeclared
        case .observed:              return BeagleTheme.truthObserved
        }
    }

    private func loomdSymbol(_ health: LoomdHealth) -> String {
        switch health.mode {
        case .down:                  return "antenna.radiowaves.left.and.right.slash"
        case .stale:                 return "clock.badge.exclamationmark"
        case .absent, .unknown:      return "questionmark.circle"
        case .observed:              return "antenna.radiowaves.left.and.right"
        }
    }

    // MARK: - The shelf: PRECISA DE VOCÊ

    private var shelfSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("PRECISA DE VOCÊ")
                    .font(.system(.caption, design: .default, weight: .semibold))
                    .tracking(1.4)
                    .foregroundStyle(.white.opacity(0.75))
                Text("\(fleet.shelf.count)")
                    .font(.system(.caption2, weight: .bold).monospacedDigit())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(.white.opacity(0.14)))
                    .foregroundStyle(.white)
                Spacer()
            }
            ForEach(fleet.shelf) { lane in
                LaneCard(lane: lane, raised: true,
                         busy: acting == lane.sid,
                         note: actionNote?.sid == lane.sid ? actionNote?.message : nil,
                         onApprove: { approve(lane) },
                         onAnswer: { answering = lane; answerText = "" },
                         onInterrupt: { interrupt(lane) },
                         onIsolate: { isolate(lane) },
                         onOpen: { onOpenLane(lane.sid) })
            }
        }
    }

    // MARK: - The calm half

    private var restSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("TRABALHANDO")
                    .font(.system(.caption, weight: .semibold))
                    .tracking(1.4)
                    .foregroundStyle(.white.opacity(0.5))
                Text("\(activeLanes.count)")
                    .font(.system(.caption2, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.35))
                Spacer()
            }
            if fleet.rest.isEmpty && fleet.shelf.isEmpty {
                emptyState
            } else {
                workingBand
                if !restingLanes.isEmpty { restingRow }
                if !unobservedLanes.isEmpty { unobservedGroup }
            }
        }
    }

    private var workingBand: some View {
        let columnSteps = [4, 3, 2].map { SessionStore.peripheralColumnCount(activeLanes.count, maxColumns: $0) }
        return ViewThatFits(in: .horizontal) {
            laneGrid(columns: columnSteps[0])
            laneGrid(columns: columnSteps[1])
            laneGrid(columns: columnSteps[2])
            laneGrid(columns: 1)
        }
    }

    private func laneGrid(columns count: Int) -> some View {
        let cols = max(count, 1)
        return LazyVGrid(
            columns: Array(
                repeating: GridItem(
                    .flexible(minimum: SessionStore.minimumColumnWidth, maximum: 620),
                    spacing: SessionStore.columnSpacing
                ),
                count: cols
            ),
            alignment: .leading,
            spacing: 6
        ) {
            ForEach(activeLanes) { lane in
                LaneRow(lane: lane,
                        busy: acting == lane.sid,
                        onOpen: { onOpenLane(lane.sid) })
            }
        }
        .frame(idealWidth: SessionStore.requiredWidth(columns: cols))
    }

    private var activeLanes: [LaneSnapshot] {
        fleet.rest.filter { SessionStore.peripheralRowModel($0).isActive }
    }

    private var restingLanes: [LaneSnapshot] {
        fleet.rest.filter { $0.state != .unknown && !SessionStore.peripheralRowModel($0).isActive }
    }

    private var restingRow: some View {
        HStack(alignment: .top, spacing: 8) {
            Text("em repouso · \(restingLanes.count)")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.3))
                .frame(width: 96, alignment: .leading)
                .padding(.top, 3)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 280), spacing: 4)],
                      alignment: .leading, spacing: 2) {
                ForEach(restingLanes) { lane in
                    LaneChip(lane: lane, onOpen: { onOpenLane(lane.sid) })
                }
            }
        }
        .padding(.top, 2)
    }

    private var unobservedLanes: [LaneSnapshot] { fleet.rest.filter { $0.state == .unknown } }

    private var unobservedGroup: some View {
        DisclosureGroup {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 280), spacing: 4)],
                      alignment: .leading, spacing: 2) {
                ForEach(unobservedLanes) { lane in
                    LaneChip(lane: lane, onOpen: { onOpenLane(lane.sid) })
                }
            }
            .padding(.top, 6)
        } label: {
            Text("\(unobservedLanes.count) anunciadas e nunca observadas")
                .font(.caption).foregroundStyle(.white.opacity(0.45))
        }
        .tint(.white.opacity(0.45))
        .padding(.top, 6)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Nenhuma lane observada ainda.")
                .font(.callout).foregroundStyle(.white.opacity(0.85))
            Text(linkExplanation)
                .font(.footnote).foregroundStyle(.white.opacity(0.6))
            Button("Tentar agora") { fleet.connect(); fleet.refresh() }
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fleetGlass(tint: nil, frosted: false)
    }

    private var linkExplanation: String {
        if CockpitToken.resolve() == nil { return CockpitToken.missingReason }
        return FleetStateStore.linkDescription(fleet.link)
    }

    private var linkFooter: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(fleet.link == .live ? BeagleTheme.truthObserved : Color.orange)
                .frame(width: 6, height: 6)
            Text(fleet.link == .live ? "broker ao vivo" : linkExplanation)
                .font(.caption2).foregroundStyle(.white.opacity(0.5))
            Spacer()
            if let at = fleet.lastFrameAt {
                Text(at, style: .relative).font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
        .padding(.top, 4)
    }

    // MARK: - Actions

    private func approve(_ lane: LaneSnapshot) {
        guard lane.approve.key != nil || lane.pendingApproval else {
            answering = lane; answerText = ""; return
        }
        act(lane) { await fleet.approve(lane) }
    }

    private func interrupt(_ lane: LaneSnapshot) { act(lane) { await fleet.interrupt(lane) } }
    private func isolate(_ lane: LaneSnapshot) { act(lane) { await fleet.isolate(lane) } }

    private func act(_ lane: LaneSnapshot, _ body: @escaping () async -> FleetStateStore.ActionResult) {
        guard acting == nil else { return }
        acting = lane.sid
        actionNote = nil
        Task {
            let out = await body()
            acting = nil
            if out.ok { haptic() } else { actionNote = ActionNote(sid: lane.sid, message: out.message) }
        }
    }

    private var approveShortcut: some View {
        Button("") { if let lane = fleet.nextApprovable { approve(lane) } }
            .keyboardShortcut(.return, modifiers: .command)
            .opacity(0)
            .accessibilityHidden(true)
    }

    private func answerSheet(_ lane: LaneSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(lane.title).font(.headline)
            Text(lane.detail)
                .font(.system(.callout, design: .serif))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            TextField("Sua resposta", text: $answerText, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...6)
            HStack {
                Button("Cancelar") { answering = nil }
                Spacer()
                Button("Enviar") {
                    fleet.answer(lane, text: answerText)
                    answering = nil
                    haptic()
                }
                .buttonStyle(.borderedProminent)
                .disabled(answerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(minWidth: 420)
        #endif
    }

    private func haptic() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        #endif
    }
}

#endif
