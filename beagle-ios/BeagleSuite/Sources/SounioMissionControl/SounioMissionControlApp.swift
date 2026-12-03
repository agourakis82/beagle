#if os(macOS)
import SwiftUI
import AppKit
import BeagleCore
import BeagleWorkbenchKit
import SwiftTerm

/// SOUNIO MISSION CONTROL — the macOS desktop workbench for Fleet, Workshop, Session, and Terminals.
@main
struct SounioMissionControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("Sounio Mission Control") {
            MissionControlWindow()
                .frame(minWidth: 980, minHeight: 640)
        }
        .defaultSize(width: 1280, height: 860)

        WindowGroup("Lane", id: "lane-terminal", for: String.self) { $lane in
            if let lane {
                LaneWindowView(lane: lane)
                    .frame(minWidth: 480, minHeight: 300)
            }
        }
        .defaultSize(width: 760, height: 480)
        .commands {
            CommandGroup(replacing: .pasteboard) {
                Button("Copiar") { copyFromActiveTerminal() }
                    .keyboardShortcut("c", modifiers: .command)
                Button("Colar") { pasteToActiveTerminal() }
                    .keyboardShortcut("v", modifiers: .command)
                Divider()
                Button("Selecionar tudo") { selectAllInActiveTerminal() }
                    .keyboardShortcut("a", modifiers: .command)
            }

            CommandGroup(replacing: .textEditing) {
                Button("Buscar…") { _ = sendFindAction(.showFindPanel) }
                    .keyboardShortcut("f", modifiers: .command)
                Button("Buscar próximo") { _ = sendFindAction(.next) }
                    .keyboardShortcut("g", modifiers: .command)
                Button("Buscar anterior") { _ = sendFindAction(.previous) }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                Button("Usar seleção para buscar") { _ = sendFindAction(.setFindString) }
                    .keyboardShortcut("e", modifiers: .command)
            }

            CommandMenu("Terminal") {
                Button("Aumentar fonte") { sendToActiveTerminal(#selector(TerminalView.increaseFontSize(_:))) }
                    .keyboardShortcut("+", modifiers: .command)
                Button("Diminuir fonte") { sendToActiveTerminal(#selector(TerminalView.decreaseFontSize(_:))) }
                    .keyboardShortcut("-", modifiers: .command)
                Button("Tamanho original") { sendToActiveTerminal(#selector(TerminalView.resetFontSize(_:))) }
                    .keyboardShortcut("0", modifiers: .command)
                Divider()
                Button("Limpar tela") { sendToActiveTerminal(#selector(TerminalView.clearScreen(_:))) }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                Divider()
                Button("Trocar de sessão…") {
                    NotificationCenter.default.post(name: .openSessionSwitcher, object: nil)
                }
                .keyboardShortcut("k", modifiers: .command)
                Divider()
                Button("Abrir lane em janela própria") {
                    NotificationCenter.default.post(name: .openLaneInWindow, object: nil)
                }
                .keyboardShortcut("t", modifiers: .command)
            }
            CommandGroup(after: .toolbar) {
                Button("Frota") { NotificationCenter.default.post(name: .missionControlGo, object: MissionControlSection.fleet) }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Oficina") { NotificationCenter.default.post(name: .missionControlGo, object: MissionControlSection.workshop) }
                    .keyboardShortcut("2", modifiers: .command)
                Button("Sessão") { NotificationCenter.default.post(name: .missionControlGo, object: MissionControlSection.session) }
                    .keyboardShortcut("3", modifiers: .command)
                Button("Terminais") { NotificationCenter.default.post(name: .missionControlGo, object: MissionControlSection.terminals) }
                    .keyboardShortcut("4", modifiers: .command)
                Divider()
                Button("Reconectar frota") {
                    NotificationCenter.default.post(name: .missionControlReconnect, object: nil)
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
    }
}

extension Notification.Name {
    static let missionControlGo = Notification.Name("missionControlGo")
    static let missionControlReconnect = Notification.Name("missionControlReconnect")
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        setbuf(stdout, nil)
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        Task { await Selftest.run() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidBecomeActive(_ notification: Notification) {
        ensureMainWindowExists()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { ensureMainWindowExists() }
        return true
    }

    private func ensureMainWindowExists() {
        let usableWindows = NSApplication.shared.windows.filter { $0.canBecomeMain && !$0.isExcludedFromWindowsMenu }
        guard usableWindows.isEmpty else { return }
        NSApplication.shared.sendAction(#selector(NSResponder.newWindowForTab(_:)), to: nil, from: nil)
        if NSApplication.shared.windows.filter({ $0.canBecomeMain }).isEmpty {
            NSLog("[mission-control] launched with zero windows and could not open one — File ▸ New Window")
        }
    }
}

enum MissionControlSection: String, CaseIterable, Identifiable, Hashable {
    case fleet     = "frota"
    case workshop  = "oficina"
    case session   = "sessao"
    case terminals = "terminals"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fleet:     return "Frota"
        case .workshop:  return "Oficina"
        case .session:   return "Sessão"
        case .terminals: return "Terminais"
        }
    }

    var question: String {
        switch self {
        case .fleet:     return "quem precisa de você"
        case .workshop:  return "está verde? o que quebrou?"
        case .session:   return "conversar com uma lane"
        case .terminals: return "entrar numa lane"
        }
    }

    var icon: String {
        switch self {
        case .fleet:     return "dot.radiowaves.left.and.right"
        case .workshop:  return "wrench.and.screwdriver"
        case .session:   return "bubble.left.and.text.bubble.right"
        case .terminals: return "apple.terminal"
        }
    }
}

struct MissionControlWindow: View {
    @State private var section: MissionControlSection = .fleet
    @State private var openLane: String?
    @State private var selectedSessionLane: String?
    @State private var fleet = FleetStateStore()
    @Environment(\.scenePhase) private var scenePhase

    private static let canvas = Color(red: 0.043, green: 0.055, blue: 0.086)

    var body: some View {
        NavigationSplitView {
            SidebarNativeRepresentable(sections: MissionControlSection.allCases, selection: $section)
                .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 300)
        } detail: {
            Group {
                switch section {
                case .fleet:
                    FleetView(fleet: fleet, onOpenLane: { lane in
                        openLane = lane
                        section = .terminals
                    })
                case .workshop:
                    WorkshopView()
                case .session:
                    let lane = SessionLane.resolvedLane(
                        roster: fleet.loomdRoster,
                        selectedLane: selectedSessionLane
                    )
                    SessionView(
                        lane: lane,
                        roster: fleet.loomdRoster,
                        lanes: fleet.lanes,
                        acceptedCapability: fleet.acceptedCapability(for: lane),
                        fleetLink: fleet.link,
                        onSelectLane: { selectedSessionLane = $0 }
                    )
                    .id(lane)
                case .terminals:
                    FleetTerminalsView(initialAgent: openLane)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Self.canvas)
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                fleetStatusToolbarPill
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .missionControlGo)) { note in
            if let s = note.object as? MissionControlSection { section = s }
        }
        .onReceive(NotificationCenter.default.publisher(for: .missionControlReconnect)) { _ in
            fleet.connect()
            fleet.refresh()
        }
        .task {
            #if DEBUG
            if let raw = UserDefaults.standard.string(forKey: "beagleOpen"),
               let s = MissionControlSection(rawValue: raw.lowercased()) {
                section = s
            }
            #endif
        }
        .task { fleet.connect() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { fleet.connect(); fleet.refresh() }
        }
        .onChange(of: section) { _, _ in fleet.connect() }
    }

    private var fleetStatusToolbarPill: some View {
        Button {
            fleet.connect()
            fleet.refresh()
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(fleetLinkColor)
                    .frame(width: 7, height: 7)
                Text(fleetLinkLabel)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                if !fleet.shelf.isEmpty {
                    Text("· \(fleet.shelf.count) aguardando")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(SwiftUI.Color(red: 1.0, green: 0.76, blue: 0.27))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
        }
        .buttonStyle(.plain)
        .help("Estado do link Loom (\(fleetLinkDetail)). Clique ou pressione ⇧⌘R para reconectar/atualizar.")
        .accessibilityLabel("Estado da frota: \(fleetLinkLabel)")
    }

    private var fleetLinkColor: SwiftUI.Color {
        switch fleet.link {
        case .live:
            return SwiftUI.Color(red: 0.20, green: 0.85, blue: 0.45)
        case .connecting, .reconnecting, .retrying:
            return SwiftUI.Color(red: 1.0, green: 0.76, blue: 0.27)
        case .failed:
            return SwiftUI.Color(red: 0.95, green: 0.36, blue: 0.36)
        case .idle:
            return .secondary
        }
    }

    private var fleetLinkLabel: String {
        switch fleet.link {
        case .live:
            return "LOOM AO VIVO (\(fleet.lanes.count))"
        case .connecting:
            return "CONECTANDO…"
        case .reconnecting:
            return "RECONECTANDO…"
        case .retrying(_, let attempts):
            return "RETENTANDO (\(attempts))"
        case .failed:
            return "LINK OFFLINE"
        case .idle:
            return "AGUARDANDO"
        }
    }

    private var fleetLinkDetail: String {
        fleet.link.failureMessage ?? (fleet.link.isConnected ? "conectado" : "em espera")
    }
}
#endif
