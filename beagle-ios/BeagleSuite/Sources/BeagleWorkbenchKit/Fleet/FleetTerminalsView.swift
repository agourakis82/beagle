#if os(iOS) || os(macOS)
import SwiftUI
import BeagleCore
#if os(iOS) || os(macOS)
import class SwiftTerm.TerminalView
#endif
#if canImport(UIKit)
import UIKit
#endif

/// Fleet Terminals screen: status-tinted agent picker (with unread and bell badges) + persistent
/// terminal container so switching lanes never tears down a live SwiftTerm buffer.
public struct FleetTerminalsView: View {
    @State private var store = FleetTerminalStore()
    @State private var showSwitcher = false
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    /// Optional lane handed over from the Fleet board ("open this one"). `nil` = last active.
    private let initialAgent: String?

    public init(initialAgent: String? = nil) { self.initialAgent = initialAgent }

    private static let canvas = Color(red: 0.106, green: 0.078, blue: 0.149)   // #1b1426
    private static let amber  = Color(red: 1.0, green: 0.76, blue: 0.27)

    public var body: some View {
        VStack(spacing: 0) {
            agentBar
            controlsBar
            statusLine
            Divider().overlay(Color.white.opacity(0.08))
            terminals
        }
        .background(Self.canvas)
        .onAppear { store.open(initialAgent ?? store.activeAgent) }
        .onChange(of: initialAgent) { _, lane in if let lane { store.open(lane) } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { store.reconnectStale() }
        }
        .background(switcherShortcut)
        .sheet(isPresented: $showSwitcher) { agentSwitcher }
        .onReceive(NotificationCenter.default.publisher(for: .openSessionSwitcher)) { _ in
            showSwitcher = true
        }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: .openLaneInWindow)) { _ in
            openWindow(id: "lane-terminal", value: store.activeAgent)
        }
        #endif
        .navigationTitle("Fleet")
    }

    #if os(macOS)
    private var terminals: some View {
        Group {
            if store.opened.isEmpty {
                ContentUnavailableView("Pick an agent", systemImage: "terminal")
            } else {
                MultiLaneTerminalView(store: store)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Self.canvas)
        .modifier(SwipeLaneSwitcherModifier(store: store))
    }
    #else
    private var terminals: some View {
        ZStack {
            ForEach(store.opened, id: \.self) { agent in
                PTYTerminalView(client: store.client(for: agent),
                                isActive: agent == store.activeAgent)
                    .opacity(agent == store.activeAgent ? 1 : 0)
                    .allowsHitTesting(agent == store.activeAgent)
            }
            if store.opened.isEmpty {
                ContentUnavailableView("Pick an agent", systemImage: "terminal")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Self.canvas)
        .modifier(SwipeLaneSwitcherModifier(store: store))
    }
    #endif

    #if os(macOS)
    private var agentBar: some View {
        AgentTabBarNative(chips: chips) { agent in
            store.open(agent)
            haptic()
        }
        .frame(height: 40)
        .background(Self.canvas)
    }

    private var chips: [AgentChip] {
        store.agents.map { agent in
            AgentChip(
                agent: agent,
                opened: store.opened.contains(agent),
                active: agent == store.activeAgent,
                stateColor: stateColor(store.state(for: agent)),
                familyColor: color(for: agent),
                title: store.title(for: agent),
                hasUnread: store.hasUnread(agent),
                hasPendingBell: store.hasPendingBell(for: agent)
            )
        }
    }
    #else
    private var agentBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(store.agents, id: \.self) { agent in
                    chip(agent)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .background(Self.canvas)
    }
    #endif

    /// Shortens a remote OSC 0/2 terminal title to fit inside a lane chip (`user@host:/path` → last path component).
    static func shortenTitle(_ title: String, maxLength: Int = 28) -> String {
        var s = title
        if let atSign = s.firstIndex(of: "@"), let colon = s[atSign...].firstIndex(of: ":") {
            let path = String(s[s.index(after: colon)...])
            let lastComponent = path.split(separator: "/").last.map(String.init) ?? path
            if !lastComponent.isEmpty { s = lastComponent }
        }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count > maxLength else { return s }
        let prefix = String(s.prefix(maxLength))
        if let space = prefix.lastIndex(of: " "), prefix.distance(from: space, to: prefix.endIndex) < 10 {
            return String(prefix[..<space]) + "…"
        }
        return prefix + "…"
    }

    private func chip(_ agent: String) -> some View {
        let active = agent == store.activeAgent
        return Button {
            store.open(agent); haptic()
        } label: {
            HStack(spacing: 6) {
                Circle().fill(color(for: agent)).frame(width: 5, height: 5)
                if store.opened.contains(agent) {
                    Circle().fill(stateColor(store.state(for: agent))).frame(width: 7, height: 7)
                }
                Text(agent)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.92))
                if let t = store.title(for: agent) {
                    Text(Self.shortenTitle(t))
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(active ? Self.amber.opacity(0.22) : Color.white.opacity(0.06))
            .overlay(Capsule().stroke(active ? Self.amber.opacity(0.6) : .clear, lineWidth: 1))
            .clipShape(Capsule())
            .overlay(alignment: .topTrailing) {
                if store.hasPendingBell(for: agent) {
                    Image(systemName: "bell.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Self.canvas)
                        .padding(2.5)
                        .background(Circle().fill(Self.amber))
                        .overlay(Circle().stroke(Self.canvas, lineWidth: 1.5))
                        .offset(x: 1, y: 1)
                        .modifier(BellPulseModifier())
                        .accessibilityLabel("\(agent) chamou você")
                } else if store.hasUnread(agent) {
                    Circle().fill(Self.amber)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(Self.canvas, lineWidth: 1.5))
                        .offset(x: 1, y: 1)
                        .accessibilityLabel("\(agent) tem saída nova")
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if store.opened.contains(agent) {
                Button("Fechar \(agent)", systemImage: "xmark.circle") { store.close(agent) }
                Button("Fechar as outras", systemImage: "rectangle.on.rectangle.slash") {
                    store.open(agent); store.closeAllExceptActive()
                }
            }
        }
    }

    #if os(macOS)
    private var controlsBar: some View {
        HStack(spacing: 10) {
            if let t = store.title(for: store.activeAgent) {
                Text(Self.shortenTitle(t, maxLength: 46))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)

            controlButton("magnifyingglass", "Buscar (⌘F)") { _ = sendFindAction(.showFindPanel) }
            controlButton("textformat.size.smaller", "Diminuir fonte (⌘−)") {
                sendToActiveTerminal(#selector(TerminalView.decreaseFontSize(_:)))
            }
            controlButton("textformat.size.larger", "Aumentar fonte (⌘+)") {
                sendToActiveTerminal(#selector(TerminalView.increaseFontSize(_:)))
            }
            controlButton("delete.left", "Limpar tela (⇧⌘K) — apaga o que está desenhado, sem mandar nada para o agente") {
                sendToActiveTerminal(#selector(TerminalView.clearScreen(_:)))
            }
            Divider().frame(height: 12).overlay(Color.white.opacity(0.12))
            controlButton("macwindow.on.rectangle", "Abrir em janela própria (⌘T) — mata a tarja: uma lane, uma janela, sem ZStack") {
                openWindow(id: "lane-terminal", value: store.activeAgent)
            }
            controlButton("rectangle.stack", "Trocar de sessão (⌘K)") { showSwitcher = true }
            controlButton("arrow.clockwise", "Reconectar esta lane") {
                store.client(for: store.activeAgent).connect()
            }
            controlButton("xmark", "Fechar \(store.activeAgent) — solta o socket e o attach no pod") {
                store.close(store.activeAgent)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Self.canvas)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
        }
    }

    private func controlButton(_ symbol: String, _ helpText: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 22, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(0.62))
        .help(helpText)
        .accessibilityLabel(helpText)
    }
    #else
    private var controlsBar: some View { EmptyView() }
    #endif

    @ViewBuilder private var statusLine: some View {
        let s = store.state(for: store.activeAgent)
        if s != .connected {
            HStack(spacing: 6) {
                Circle().fill(stateColor(s)).frame(width: 7, height: 7)
                Text(statusText(s)).font(.caption2).foregroundStyle(.white.opacity(0.7))
                if case .failed = s {
                    Button("Retry") { store.client(for: store.activeAgent).connect() }
                        .font(.caption2).buttonStyle(.borderless).tint(Self.amber)
                }
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background(Self.canvas)
        }
    }

    private var switcherShortcut: some View {
        Button("Switch agent") { showSwitcher = true }
            .keyboardShortcut("k", modifiers: .command)
            .opacity(0).frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }

    private var agentSwitcher: some View {
        NavigationStack {
            List(store.agents, id: \.self) { agent in
                Button {
                    store.open(agent); haptic(); showSwitcher = false
                } label: {
                    HStack {
                        Circle().fill(color(for: agent)).frame(width: 6, height: 6)
                        Circle().fill(stateColor(store.state(for: agent))).frame(width: 8, height: 8)
                        Text(agent).font(.system(.body, design: .monospaced))
                        if store.hasUnread(agent) {
                            Circle().fill(Self.amber).frame(width: 7, height: 7)
                        }
                        Spacer()
                        if agent == store.activeAgent {
                            Image(systemName: "checkmark").foregroundStyle(Self.amber)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .navigationTitle("Trocar de sessão")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { showSwitcher = false }
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
    }

    private func haptic() {
        #if canImport(UIKit) && os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }

    private func statusText(_ s: PTYClient.State) -> String {
        switch s {
        case .idle: return "idle"
        case .connecting: return "connecting…"
        case .reconnecting: return "reconnecting…"
        case .connected: return "connected"
        case .failed(let m): return "offline — \(m)"
        }
    }

    private func stateColor(_ s: PTYClient.State) -> Color {
        switch s {
        case .connected: return Color(red: 0.20, green: 0.85, blue: 0.45)
        case .connecting, .reconnecting: return Self.amber
        case .failed: return Color(red: 0.95, green: 0.36, blue: 0.36)
        case .idle: return .gray
        }
    }

    private func color(for agent: String) -> Color { BeagleTheme.familyColor(LaneFamily.of(agent)) }
}

private struct BellPulseModifier: ViewModifier {
    @State private var isExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(reduceMotion ? 1 : (isExpanded ? 1.18 : 1))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.7).repeatCount(6, autoreverses: true)) {
                    isExpanded = true
                }
            }
    }
}

/// Horizontal swipe gesture to cycle lanes on iOS only (on macOS, a parent `DragGesture` intercepts
/// right-click and text-selection events before `SwiftTerm` receives them).
private struct SwipeLaneSwitcherModifier: ViewModifier {
    let store: FleetTerminalStore

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 30)
                    .onEnded { v in
                        let dx = v.translation.width, dy = v.translation.height
                        if abs(dx) > 80, abs(dx) > abs(dy) * 1.5 {
                            store.cycle(dx < 0 ? 1 : -1)
                        }
                    }
            )
        #else
        content
        #endif
    }
}
#endif
