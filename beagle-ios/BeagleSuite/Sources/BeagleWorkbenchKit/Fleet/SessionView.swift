#if os(iOS) || os(macOS)
import SwiftUI
import BeagleCore

// SESSION ("Sessão") — steer a protocol lane without attaching a terminal.
public struct SessionView: View {
    @State private var store: SessionStore
    @State private var draftText: String = ""
    /// Whether the next submission steers the running turn rather than starting a new prompt.
    @State private var isSteering = false
    @FocusState private var isComposerFocused: Bool

    private let onSelectLane: ((String) -> Void)?
    private let roster: [String]
    private let acceptedCapability: LaneInputCapability?
    private let fleetLink: FleetStateStore.Link?
    private let lanes: [LaneSnapshot]

    /// Cross-column scroll target driven by clicking an item in the changes inspector.
    @State private var scrollTarget: Int?

    public init(
        store: SessionStore,
        roster: [String] = FleetEndpoint.loomdLanes,
        lanes: [LaneSnapshot] = [],
        acceptedCapability: LaneInputCapability? = nil,
        fleetLink: FleetStateStore.Link? = nil,
        onSelectLane: ((String) -> Void)? = nil
    ) {
        _store = State(initialValue: store)
        self.roster = roster
        self.lanes = lanes
        self.acceptedCapability = acceptedCapability
        self.fleetLink = fleetLink
        self.onSelectLane = onSelectLane
    }

    public init(
        lane: String,
        roster: [String] = FleetEndpoint.loomdLanes,
        lanes: [LaneSnapshot] = [],
        acceptedCapability: LaneInputCapability? = nil,
        fleetLink: FleetStateStore.Link? = nil,
        onSelectLane: ((String) -> Void)? = nil
    ) {
        _store = State(initialValue: SessionStore(lane: lane))
        self.roster = roster
        self.lanes = lanes
        self.acceptedCapability = acceptedCapability
        self.fleetLink = fleetLink
        self.onSelectLane = onSelectLane
    }

    public var body: some View {
        HStack(spacing: 0) {
            laneRail
            Divider().overlay(BeagleTheme.hairline)
            VStack(spacing: 0) {
                headerView
                Divider().overlay(BeagleTheme.hairline)
                timelineScrollView
                if let n = store.note { refusalBanner(n) }
                composerView
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider().overlay(BeagleTheme.hairline)
            changesInspector
        }
        .background(BeagleTheme.surface0)
        .environment(\.colorScheme, .dark)
        .onAppear { store.start() }
        .onDisappear { store.stop() }
    }

    // MARK: - Left column: lane rail

    private var laneRail: some View {
        let groups = SessionStore.railGroups(roster: roster, lanes: lanes)
        return ScrollView {
            VStack(alignment: .leading, spacing: BeagleSpacing.sm) {
                if !groups.needsAttention.isEmpty {
                    railSection("precisa de você", groups.needsAttention)
                }
                railSection(groups.needsAttention.isEmpty ? "lanes" : "demais", groups.others)
            }
            .padding(BeagleSpacing.xs)
        }
        .frame(width: 200)
        .background(BeagleTheme.surface1)
    }

    private func railSection(_ title: String, _ sids: [String]) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(BeagleTheme.textTertiary)
                .padding(.horizontal, 6).padding(.top, 6).padding(.bottom, 2)
            ForEach(sids, id: \.self) { sid in railRow(sid) }
        }
    }

    private func railRow(_ sid: String) -> some View {
        let active = sid == store.lane
        let snapshot = lanes.first { $0.sid == sid }
        return Button { onSelectLane?(sid) } label: {
            HStack(spacing: 6) {
                Circle().fill(BeagleTheme.familyColor(LaneFamily.of(sid))).frame(width: 6, height: 6)
                Text(sid)
                    .font(.system(size: 12, weight: active ? .semibold : .regular, design: .monospaced))
                    .foregroundStyle(active ? BeagleTheme.textPrimary : BeagleTheme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let s = snapshot {
                    Text(s.state.glyph)
                        .font(.system(size: 10))
                        .foregroundStyle(s.needsOperator ? BeagleTheme.accent : BeagleTheme.textTertiary)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(active ? BeagleTheme.surface2 : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: BeagleRadius.sm))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(snapshot?.detail ?? sid)
    }

    // MARK: - Right column: changes inspector

    private var changesInspector: some View {
        let turnsWithDiff = store.turns.filter(\.hasDiff)
        return VStack(alignment: .leading, spacing: 0) {
            Text("MUDANÇAS")
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(BeagleTheme.textTertiary)
                .padding(.horizontal, BeagleSpacing.sm).padding(.top, BeagleSpacing.sm).padding(.bottom, 6)
            Divider().overlay(BeagleTheme.hairline)
            ScrollView {
                VStack(alignment: .leading, spacing: BeagleSpacing.xs) {
                    if turnsWithDiff.isEmpty {
                        Text("Nenhuma mudança proposta nesta sessão ainda.")
                            .font(.system(size: 11))
                            .foregroundStyle(BeagleTheme.textTertiary)
                            .padding(BeagleSpacing.sm)
                    } else {
                        ForEach(turnsWithDiff) { turn in inspectorRow(turn) }
                    }
                }
                .padding(BeagleSpacing.xs)
            }
        }
        .frame(width: 260)
        .background(BeagleTheme.surface1)
    }

    private func inspectorRow(_ turn: SessionTurn) -> some View {
        Button { scrollTarget = turn.id } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text("turno \(turnNumber(turn))")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(BeagleTheme.textTertiary)
                    if turn.requiresApproval {
                        Image(systemName: "hand.raised.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(BeagleTheme.accent)
                    }
                }
                if let prompt = turn.prompt {
                    Text(prompt)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(BeagleTheme.textPrimary)
                        .lineLimit(2)
                }
                ForEach(changedFiles(turn), id: \.self) { file in
                    Text(file)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(BeagleTheme.textSecondary)
                        .lineLimit(1).truncationMode(.head)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(BeagleSpacing.xs)
            .background(RoundedRectangle(cornerRadius: BeagleRadius.sm).fill(BeagleTheme.surface2))
        }
        .buttonStyle(.plain)
    }

    private func turnNumber(_ turn: SessionTurn) -> Int {
        guard let i = store.turns.firstIndex(where: { $0.id == turn.id }) else { return 0 }
        return store.turns.prefix(i + 1).filter { $0.prompt != nil }.count
    }

    private func changedFiles(_ turn: SessionTurn) -> [String] {
        var files: [String] = []
        for step in turn.steps {
            let patch: String?
            switch step {
            case .diff(_, let p, _): patch = p
            case .approval(_, _, _, let d, _): patch = d
            default: patch = nil
            }
            guard let patch else { continue }
            for line in patch.split(separator: "\n") where line.hasPrefix("+++ b/") {
                let file = String(line.dropFirst(6))
                if !files.contains(file) { files.append(file) }
            }
        }
        return files
    }

    // MARK: - Header

    /// `internal` seam so `SessionSnapshotTests` can rasterize the header directly.
    var headerView: some View {
        HStack(spacing: BeagleSpacing.sm) {
            Text(store.lane)
                .font(.system(.headline, weight: .semibold))
                .foregroundStyle(BeagleTheme.textPrimary)
            Text("sessão de protocolo")
                .font(.caption2)
                .foregroundStyle(BeagleTheme.textTertiary)
            Spacer()
            Label("medido no protocolo", systemImage: "circle.fill")
                .labelStyle(.titleAndIcon)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(BeagleTheme.truthObserved)
                .imageScale(.small)
            if store.isTurnActive { turnControls }
            linkStatusView
        }
        .padding(.horizontal, BeagleSpacing.md)
        .padding(.vertical, BeagleSpacing.sm)
    }

    @ViewBuilder
    private var linkStatusView: some View {
        switch store.link {
        case .live:
            if let at = store.lastPollAt {
                Text(at, style: .relative)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(BeagleTheme.textTertiary)
            }
        case .idle:
            Text("parada").font(.caption2).foregroundStyle(BeagleTheme.textTertiary)
        case .failed(let reason):
            Label(reason, systemImage: "exclamationmark.triangle.fill")
                .font(.caption2)
                .foregroundStyle(BeagleTheme.stateError)
                .lineLimit(1)
        }
    }

    private var turnControls: some View {
        HStack(spacing: 6) {
            if let label = SessionStore.guidanceActionLabel(acceptedCapability) {
                Button {
                    isSteering = true
                    isComposerFocused = true
                } label: {
                    Label(label, systemImage: "arrow.triangle.branch")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(BeagleTheme.accent)
                .help("Acrescenta instrução ao turno em curso, sem descartar o que ele já fez")
            }

            Button {
                Task { await store.controlTurn(interrupt: true) }
            } label: {
                Label("Parar", systemImage: "stop.circle")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(BeagleTheme.stateError)
            .help("Encerra o turno. O trabalho já feito é descartado.")
        }
        .disabled(store.isSending)
    }

    // MARK: - Timeline

    private var timelineScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                contentView
                    .padding(.horizontal, BeagleSpacing.md)
                    .padding(.vertical, BeagleSpacing.md)
            }
            .onChange(of: store.steps.count) { _, _ in
                withAnimation(BeagleMotion.fast) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: scrollTarget) { _, target in
                guard let target else { return }
                withAnimation(BeagleMotion.fast) { proxy.scrollTo(target, anchor: .top) }
            }
        }
    }

    /// `internal` seam so `SessionSnapshotTests` can rasterize the timeline without `ScrollView`.
    var contentView: some View {
        LazyVStack(alignment: .leading, spacing: BeagleSpacing.md) {
            if store.steps.isEmpty && store.streaming == nil { emptyState }
            ForEach(Array(store.turns.enumerated()), id: \.element.id) { i, turn in
                SessionTurnView(
                    turn: turn,
                    number: store.turns.prefix(i + 1).filter { $0.prompt != nil }.count,
                    isActive: i == store.turns.count - 1 && store.isTurnActive,
                    isSending: store.isSending,
                    onApprove: { allow in Task { await store.approve(allow) } }
                )
                .id(turn.id)
            }
            if let partial = store.streaming { streamingRow(partial) }
            Color.clear.frame(height: 1).id("bottom")
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: BeagleSpacing.xs) {
            Text("Nenhum turno ainda nesta sessão.")
                .font(.callout).foregroundStyle(BeagleTheme.textSecondary)
            Text("Mande um pedido abaixo — ele vai pelo protocolo, não por digitação num terminal.")
                .font(.footnote).foregroundStyle(BeagleTheme.textTertiary)
        }
        .padding(.vertical, BeagleSpacing.lg)
    }

    private func streamingRow(_ text: String) -> some View {
        TimelineRail(marker: "●", color: BeagleTheme.accent) {
            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text(text)
                    .font(.system(.body))
                    .foregroundStyle(BeagleTheme.textPrimary)
                    .textSelection(.enabled)
                StreamingCursorView()
            }
            .frame(maxWidth: 720, alignment: .leading)
        }
    }

    private func refusalBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: BeagleSpacing.xs) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(BeagleTheme.stateError)
            Text(text)
                .font(.footnote)
                .foregroundStyle(BeagleTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(BeagleSpacing.sm)
        .background(BeagleTheme.surface2)
        .padding(.horizontal, BeagleSpacing.md)
    }

    // MARK: - Composer

    @ViewBuilder
    private var composerView: some View {
        if let placeholder = SessionStore.composerPlaceholder(acceptedCapability) {
            HStack(alignment: .bottom, spacing: BeagleSpacing.sm) {
                TextField(isSteering ? placeholder : "pedir a \(store.lane)…", text: $draftText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...6)
                    .font(.system(.body))
                    .foregroundStyle(BeagleTheme.textPrimary)
                    .focused($isComposerFocused)
                    .padding(.horizontal, BeagleSpacing.sm)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: BeagleRadius.md).fill(BeagleTheme.surface2)
                    )
                    .onSubmit(submitDraft)

                Button(action: submitDraft) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .foregroundStyle(canSend ? BeagleTheme.surface0 : BeagleTheme.textTertiary)
                .background(
                    Circle().fill(canSend ? BeagleTheme.accent : BeagleTheme.surface2)
                )
                .disabled(!canSend)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Enviar (⌘↩)")
            }
            .padding(BeagleSpacing.md)
            .background(BeagleTheme.surface1)
        } else {
            missingComposerView
                .padding(BeagleSpacing.md)
                .background(BeagleTheme.surface1)
        }
    }

    @ViewBuilder
    private var missingComposerView: some View {
        switch SessionStore.missingComposerReason(acceptedCapability) {
        case .readOnlyObserved: readOnlyBanner
        case .capabilityUnknown: unknownCapabilityView
        case nil: EmptyView()
        }
    }

    @ViewBuilder
    private var unknownCapabilityView: some View {
        switch SessionStore.unknownCapabilityCause(link: fleetLink) {
        case .transient: awaitingCapabilityBanner
        case .linkDown(let reason): linkDownBanner(reason)
        }
    }

    private func linkDownBanner(_ reason: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "wifi.slash")
            Text(reason)
        }
        .font(.system(size: 12))
        .foregroundStyle(BeagleTheme.stateError)
        .padding(.horizontal, 12).padding(.vertical, 10)
    }

    private var readOnlyBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "eye")
            Text("observada pelo transcript — fale com ela pelo terminal")
        }
        .font(.system(size: 12))
        .foregroundStyle(.white.opacity(0.55))
        .padding(.horizontal, 12).padding(.vertical, 10)
    }

    private var awaitingCapabilityBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "questionmark.circle")
            Text("aguardando o servidor declarar o que esta lane aceita…")
        }
        .font(.system(size: 12))
        .foregroundStyle(.white.opacity(0.55))
        .padding(.horizontal, 12).padding(.vertical, 10)
    }

    private var canSend: Bool {
        !store.isSending && !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func submitDraft() {
        guard canSend else { return }
        let text = draftText
        draftText = ""
        let steer = isSteering
        isSteering = false
        Task {
            let ok = steer
                ? await store.controlTurn(interrupt: false, text: text)
                : await store.send(text)
            if !ok { draftText = text; isSteering = steer }
        }
    }
}
#endif
