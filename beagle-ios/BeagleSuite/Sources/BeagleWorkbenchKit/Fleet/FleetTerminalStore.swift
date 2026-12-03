#if os(iOS) || os(macOS)
import Foundation
import Observation
import BeagleCore

/// Owns one PTYClient per *opened* agent so switching agents never reconnects.
/// Lazy: a client is created only when an agent is first opened (bounds memory).
/// Persists the last active agent across launches.
@MainActor
@Observable
public final class FleetTerminalStore {
    public private(set) var clients: [String: PTYClient] = [:]
    public var activeAgent: String { didSet { persistActive() } }
    public private(set) var opened: [String] = []
    /// Per-agent activity counter last "seen" (when it was active) — drives unread badges.
    private var seen: [String: Int] = [:]
    private let endpoint: FleetEndpoint
    private static let lastAgentKey = "fleetLastAgent"

    public init(endpoint: FleetEndpoint = FleetEndpoint()) {
        self.endpoint = endpoint
        let saved = UserDefaults.standard.string(forKey: Self.lastAgentKey)
        self.activeAgent = (saved.flatMap { FleetEndpoint.hasTerminal($0) ? $0 : nil })
            ?? (FleetEndpoint.terminalAgents.first ?? "claude-1")
    }

    /// Roster of tmux-backed terminal lanes.
    public var agents: [String] { FleetEndpoint.terminalAgents }

    /// Returns the (lazily created, kept-alive) client for an agent and marks it opened.
    public func client(for agent: String) -> PTYClient {
        if let c = clients[agent] { return c }
        let c = PTYClient(agent: agent, endpoint: endpoint)
        clients[agent] = c
        opened.append(agent)
        return c
    }

    /// Adopts an offline/mock `PTYClient` without opening a socket (test seam).
    public func adopt(_ agent: String, client: PTYClient) {
        clients[agent] = client
        if !opened.contains(agent) { opened.append(agent) }
    }

    public func open(_ agent: String) {
        guard FleetEndpoint.hasTerminal(agent) else { return }
        let c = client(for: agent)
        seen[agent] = c.activity
        acknowledgedBells[agent] = c.bellCount
        activeAgent = agent
    }

    /// Switch to the next/previous agent in the roster (for swipe).
    public func cycle(_ delta: Int) {
        let list = FleetEndpoint.terminalAgents
        guard let i = list.firstIndex(of: activeAgent) else { return }
        let n = ((i + delta) % list.count + list.count) % list.count
        open(list[n])
    }

    /// Connection state for an agent WITHOUT creating/opening it (idle if never opened).
    public func state(for agent: String) -> PTYClient.State {
        clients[agent]?.state ?? .idle
    }

    /// Terminal title announced by an open lane (OSC 0/2), or `nil` when empty or identical to the agent name.
    public func title(for agent: String) -> String? {
        guard let t = clients[agent]?.title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !t.isEmpty, t != agent else { return nil }
        return t
    }

    /// Whether a terminal bell fired for this lane since it was last viewed.
    public func hasPendingBell(for agent: String) -> Bool {
        guard let c = clients[agent] else { return false }
        return c.bellCount > (acknowledgedBells[agent] ?? 0)
    }
    private var acknowledgedBells: [String: Int] = [:]

    public func hasUnread(_ agent: String) -> Bool {
        guard agent != activeAgent, let c = clients[agent] else { return false }
        return c.activity > (seen[agent] ?? 0)
    }

    /// Closes a lane's socket and removes its client so `tmux attach` can dematerialize on the pod.
    public func close(_ agent: String) {
        guard let c = clients.removeValue(forKey: agent) else { return }
        c.disconnect()
        opened.removeAll { $0 == agent }
        seen[agent] = nil
        acknowledgedBells[agent] = nil
        if activeAgent == agent, let next = opened.first { activeAgent = next }
    }

    /// Close everything except the active lane.
    public func closeAllExceptActive() {
        for agent in opened where agent != activeAgent { close(agent) }
    }

    /// Reconnect any dropped sessions (call on foreground).
    public func reconnectStale() {
        for c in clients.values where c.state != .connected && c.state != .connecting {
            c.connect()
        }
    }

    private func persistActive() {
        UserDefaults.standard.set(activeAgent, forKey: Self.lastAgentKey)
    }
}
#endif
