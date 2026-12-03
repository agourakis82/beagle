import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking   // URLRequest/URLSession live here on non-Apple platforms
#endif

/// Connection details for the fleet's **Loom** transport (`/ws/loom`) — the live broker that
/// multiplexes every agent session over ONE WebSocket (server/loom/protocol.mjs). This replaces
/// the dead P0 `/pty/<agent>` gateway (Rust, source lost).
///
/// Auth: the Loom upgrade accepts a `tailscale-user-login` header (injected by the tailnet
/// gateway when the device is on the tailnet) OR an `x-cockpit-token`. So with `token == nil`
/// and a tailnet `host`, no secret is needed — same posture as the old pod-gated `/pty`.
public struct FleetEndpoint: Sendable {
    /// The real workspace agent lanes — tmux session ids on `sounio-workspace-control-0`,
    /// allowlisted in `platform-bridge.mjs` and seeded into the Loom broker.
    ///
    /// Roster of TERMINAL lanes: each entry has an underlying tmux session that `FleetTerminalStore`
    /// attaches a PTY to. For protocol-level action allowlisting, see `actionableLanes`.
    public static let terminalAgents: [String] = [
        "claude-1", "claude-2", "claude-3",
        "codex-1", "codex-2", "codex-3",
        "kimi-cli1", "kimi-cli2",
        "grok-cli1", "grok-cli2", "grok-cli3", "grok-cli4", "grok-cli5",
        "cursor-1", "cursor-2", "cursor-3",
        "glm-cli1", "glm-cli2",
        "minimax-cli1", "minimax-cli2", "minimax-cli3",
        "repo",
    ]

    /// Lanes served by **loomd** (protocol supervisor, JSON-RPC inside the pod). They appear on
    /// the board and accept actions, but have NO tmux session: opening a terminal for one fails.
    ///
    /// Seeded mirror of `SOUNIO_LOOMD_LANES` on the pod launcher until the server's live roster
    /// frame arrives via `FleetStateStore.loomdRoster`.
    public static let loomdLanes: [String] = ["claude-1", "claude-2", "claude-3", "claude-4", "codex-4", "loom-1"]

    /// Every lane the board can act on: terminal lanes + loomd protocol lanes.
    public static let actionableLanes: [String] = terminalAgents + loomdLanes

    public let host: String
    public let scheme: String
    /// Optional cockpit token → sent as `x-cockpit-token` on the WS upgrade. Nil = rely on the
    /// tailnet gateway (`tailscale-user-login`). Set it to reach the public HTTPS gateway.
    public let token: String?

    public init(
        host: String = "sounio-cockpit.tail21cbc4.ts.net",
        scheme: String = "ws",
        token: String? = nil
    ) {
        self.host = host
        self.scheme = scheme
        self.token = CockpitToken.resolve(explicit: token)
    }

    /// Whether the board can act on this lane (keystroke, isolation, RPC) — includes loomd lanes.
    public static func isKnownAgent(_ agent: String) -> Bool {
        actionableLanes.contains(agent)
    }

    /// Whether a tmux terminal exists for this lane. Strictly narrower than `isKnownAgent`.
    public static func hasTerminal(_ agent: String) -> Bool {
        terminalAgents.contains(agent)
    }

    /// The single multiplexed Loom socket: `ws(s)://<host>/ws/loom`. Every lane shares it;
    /// the agent is selected per-connection via a `subscribe` frame, not via the path.
    public func loomURL() -> URL? {
        var c = URLComponents()
        c.scheme = scheme
        c.host = host
        c.path = "/ws/loom"
        return c.url
    }

    /// A `URLRequest` for the WS upgrade, carrying the optional `x-cockpit-token` header.
    public func loomRequest() -> URLRequest? {
        guard let url = loomURL() else { return nil }
        var req = URLRequest(url: url)
        if let token, !token.isEmpty {
            req.setValue(token, forHTTPHeaderField: "x-cockpit-token")
        }
        return req
    }

    /// The Workshop reading: `http(s)://<host>/api/mobile/v1/oficina`, same auth posture as the
    /// Loom socket (tailnet header, or the cockpit token via the public gateway).
    public func workshopRequest() -> URLRequest? {
        var c = URLComponents()
        c.scheme = (scheme == "wss") ? "https" : "http"
        c.host = host
        c.path = "/api/mobile/v1/oficina"
        guard let url = c.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token, !token.isEmpty { req.setValue(token, forHTTPHeaderField: "x-cockpit-token") }
        return req
    }

    /// The coordination reading: shared-tree hazards, live claims, and their conflicts.
    public func coordRequest() -> URLRequest? { jsonRequest(path: "/api/mobile/v1/coord") }

    // MARK: - Acting on a lane (HTTP one-shot, never an attach)

    /// The only keystrokes the cockpit will deliver, by name. Mirrors `LANE_KEYS` in
    /// `platform-bridge.mjs`; the server refuses anything else, so this is a convenience, not
    /// the guard. `esc` interrupts and confirms nothing — it is the one key valid on a busy lane.
    public enum LaneKey: String, Sendable, CaseIterable {
        case enter, y, esc
    }

    /// Press ONE named key in a lane, via `tmux send-keys` — no attach, so it never becomes a
    /// tmux client and never resizes panes.
    public func laneKeyRequest(sid: String, key: LaneKey) -> URLRequest? {
        guard Self.isKnownAgent(sid) else { return nil }
        guard var req = jsonRequest(path: "/api/mobile/v1/lanes/\(sid)/key") else { return nil }
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Self.encode(["key": key.rawValue]).data(using: .utf8)
        return req
    }

    /// Answer a typed RPC approval request on a protocol lane (`/approve`).
    public func laneApproveRequest(sid: String, allow: Bool = true) -> URLRequest? {
        guard !sid.isEmpty, sid.count <= 64,
              sid.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return nil }
        guard var req = jsonRequest(path: "/api/mobile/v1/lanes/\(sid)/approve") else { return nil }
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Self.encode(["allow": allow]).data(using: .utf8)
        return req
    }

    /// Send a free-text prompt to a protocol lane.
    public func lanePromptRequest(sid: String, text: String) -> URLRequest? {
        guard Self.isLaneName(sid) else { return nil }
        guard var req = jsonRequest(path: "/api/mobile/v1/lanes/\(sid)/prompt") else { return nil }
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["text": text])
        return req
    }

    /// Interrupt the active turn or steer it with additional instructions.
    public func laneTurnRequest(sid: String, interrupt: Bool, text: String = "") -> URLRequest? {
        guard Self.isLaneName(sid) else { return nil }
        guard interrupt || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let action = interrupt ? "interrupt" : "steer"
        guard var req = jsonRequest(path: "/api/mobile/v1/lanes/\(sid)/\(action)") else { return nil }
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = interrupt ? Data("{}".utf8) : (try? JSONSerialization.data(withJSONObject: ["text": text]))
        return req
    }

    /// Fetch conversation events starting after `since` (`seq` cursor).
    public func laneTurnsRequest(sid: String, since: Int) -> URLRequest? {
        guard Self.isLaneName(sid), since >= 0 else { return nil }
        return jsonRequest(path: "/api/mobile/v1/lanes/\(sid)/turns", query: ["since": String(since)])
    }

    /// Charset check for lane names embedded in URL paths (mirrors `SAFE_LOOMD_LANE` on server).
    static func isLaneName(_ sid: String) -> Bool {
        !sid.isEmpty && sid.count <= 64
            && sid.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    public func laneIsolateRequest(sid: String) -> URLRequest? {
        guard Self.isKnownAgent(sid) else { return nil }
        guard var req = jsonRequest(path: "/api/mobile/v1/lanes/\(sid)/isolate") else { return nil }
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data("{}".utf8)
        return req
    }

    private func jsonRequest(path: String, query: [String: String] = [:]) -> URLRequest? {
        var c = URLComponents()
        c.scheme = (scheme == "wss") ? "https" : "http"
        c.host = host
        c.path = path
        if !query.isEmpty {
            c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = c.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token, !token.isEmpty { req.setValue(token, forHTTPHeaderField: "x-cockpit-token") }
        return req
    }

    // MARK: - Loom client frames (see server/loom/protocol.mjs CLIENT_TYPES)

    /// Attach to a lane: server replies `{t:"scrollback"}` then streams `{t:"data"}`.
    public static func subscribeFrame(sid: String) -> String {
        encode(["t": "subscribe", "sid": sid])
    }

    /// Detach without killing the lane (broker dematerializes on last subscriber).
    public static func unsubscribeFrame(sid: String) -> String {
        encode(["t": "unsubscribe", "sid": sid])
    }

    /// Keyboard/stdin → lane. `data` is JSON-string-escaped by JSONSerialization.
    public static func inputFrame(sid: String, data: String) -> String {
        encode(["t": "input", "sid": sid, "data": data])
    }

    /// Tell the lane's pty its viewport (tmux only repaints once it knows the client size).
    public static func resizeFrame(sid: String, cols: Int, rows: Int) -> String {
        encode(["t": "resize", "sid": sid, "cols": cols, "rows": rows])
    }

    /// Ask for the current session roster (also sent unprompted on connect).
    public static func listFrame() -> String {
        encode(["t": "list"])
    }

    /// Robust JSON encoding via JSONSerialization (correct escaping for input payloads).
    static func encode(_ obj: [String: Any]) -> String {
        guard
            let d = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
            let s = String(data: d, encoding: .utf8)
        else { return "{}" }
        return s
    }
}
