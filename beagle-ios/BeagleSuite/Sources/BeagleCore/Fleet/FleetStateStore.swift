import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Observation

/// The Fleet board's data source: ONE Loom socket that only listens for roster/state frames
/// and never subscribes to a lane. Cheap by construction — it carries no terminal bytes, so the
/// board stays live on a phone without streaming 11 PTYs.
///
/// It publishes what the broker observed, including staleness. When the socket drops, lanes are
/// NOT cleared: they keep their last verdict and age visibly, because a board that blanks on a
/// blip is worse than one that admits its data is old.
@MainActor
@Observable
public final class FleetStateStore {
    public enum Link: ConnectionStateRepresentable {
        case idle, connecting, live, reconnecting
        /// Repeated drops past `maxRetries`, while the background reconnect loop keeps running
        /// with capped backoff (`nextRetryDelayMs`).
        case retrying(reason: String, attempts: Int)
        /// Stopped permanently due to configuration error (invalid endpoint).
        case failed(String)

        public var isConnected: Bool { self == .live }

        public var isConnecting: Bool {
            switch self {
            case .connecting, .reconnecting, .retrying:
                return true
            case .idle, .live, .failed:
                return false
            }
        }

        public var failureMessage: String? {
            switch self {
            case .failed(let message):
                return message
            case .retrying(let reason, _):
                return reason
            case .idle, .connecting, .live, .reconnecting:
                return nil
            }
        }

        public var truthMode: TruthMode {
            switch self {
            case .live:
                return .observed
            case .idle:
                return .declared
            case .connecting, .reconnecting, .retrying, .failed:
                return .stale
            }
        }
    }

    public private(set) var link: Link = .idle
    public private(set) var lanes: [LaneSnapshot] = []
    /// When the board last heard anything at all from the broker.
    public private(set) var lastFrameAt: Date?

    /// Health of the measured protocol source (loomd), from the `loomd:{…}` block in `sessions` frames.
    public private(set) var loomd: LoomdHealth?

    /// Protocol lanes from the server when observed; seeded fallback before the first frame.
    public var loomdRoster: [String] {
        guard let l = loomd, l.mode == .observed, !l.roster.isEmpty else {
            return FleetEndpoint.loomdLanes
        }
        return l.roster
    }

    /// What the lane accepts, according to the server. `nil` when the lane is absent from the
    /// latest frame — `nil` prevents the UI from offering an unsupported gesture.
    public func acceptedCapability(for sid: String) -> LaneInputCapability? {
        lanes.first { $0.sid == sid }?.acceptedCapability
    }

    /// Client latch: whether loomd has ever responded during this session.
    private var loomdEverObserved = false

    /// Measured lanes that disappeared alongside a loomd outage, accumulated client-side.
    private var loomdLost: Set<String> = []

    private let endpoint: FleetEndpoint
    private let session: URLSession
    private var task: URLSessionWebSocketTask?
    private var loop: Task<Void, Never>?
    private var retries = 0
    /// Threshold at which `link` transitions from `.reconnecting` to `.retrying` (retry never stops).
    private let maxRetries = 12

    public init(endpoint: FleetEndpoint = FleetEndpoint()) {
        self.endpoint = endpoint
        self.session = URLSession(configuration: .default)
    }

    /// Lanes blocked on the operator — the "PRECISA DE VOCÊ" shelf.
    public var shelf: [LaneSnapshot] { FleetBoard.shelf(lanes) }
    /// Everything else, calm.
    public var rest: [LaneSnapshot] { FleetBoard.rest(lanes) }
    /// What ⌘↩ would clear (nil when nothing can be honestly approved with one keystroke).
    public var nextApprovable: LaneSnapshot? { FleetBoard.oldestApprovable(lanes) }

    /// Static fixture store with no live WebSocket, for snapshots and unit tests.
    public static func fixture(
        lanes: [LaneSnapshot],
        loomd: LoomdHealth? = nil,
        link: Link = .live,
        lastFrameAt: Date? = Date()
    ) -> FleetStateStore {
        let c = FleetStateStore()
        c.lanes = lanes
        c.loomd = loomd
        c.link = link
        c.lastFrameAt = lastFrameAt
        c.isFixture = true
        return c
    }

    /// Hard guard: a fixture store never opens a network socket.
    public private(set) var isFixture = false

    public func connect() {
        guard !isFixture else { return }
        guard link != .live && link != .connecting else { return }
        guard let request = endpoint.loomRequest() else { link = .failed("bad endpoint"); return }
        task?.cancel(with: .goingAway, reason: nil)
        closedByCaller = false
        link = (retries == 0) ? .connecting : .reconnecting
        trace("connect -> \(request.url?.absoluteString ?? "?") token=\(endpoint.token == nil ? "nil" : "sim")")
        let t = session.webSocketTask(with: request)
        task = t
        t.resume()
        send(FleetEndpoint.listFrame())
        startLoop()
    }

    public func disconnect() {
        loop?.cancel(); loop = nil
        closedByCaller = true
        task?.cancel(with: .goingAway, reason: nil); task = nil
        link = .idle; retries = 0
        trace("disconnect (requested by caller)")
    }

    /// Set by `disconnect()` so a late error from the socket cannot schedule a reconnect.
    private var closedByCaller = false

    /// What an action did, in words the card can show.
    public struct ActionResult: Sendable, Equatable {
        public let ok: Bool
        public let message: String
        public static let sent = ActionResult(ok: true, message: "")
    }

    /// Transport mechanism used to approve a waiting lane.
    public enum ApproveTransport: Sendable, Equatable {
        /// Typed RPC approval answered via loomd.
        case rpc
        /// Terminal screen lane: one named keystroke delivered via `send-keys`.
        case key(FleetEndpoint.LaneKey)
        /// Open question requiring a typed sentence.
        case answer
    }

    public nonisolated static func approveTransport(for lane: LaneSnapshot) -> ApproveTransport {
        if lane.pendingApproval { return .rpc }
        if let k = lane.approve.key { return .key(k) }
        return .answer
    }

    @discardableResult
    public func approve(_ lane: LaneSnapshot) async -> ActionResult {
        if Self.approveTransport(for: lane) == .rpc {
            guard let req = endpoint.laneApproveRequest(sid: lane.sid, allow: true) else {
                return ActionResult(ok: false, message: "lane fora do allowlist: \(lane.sid)")
            }
            let out = await post(req)
            if out.ok { refresh() }
            return out
        }
        guard let key = lane.approve.key else {
            return ActionResult(ok: false, message: "essa lane pede uma resposta digitada — abra o terminal")
        }
        return await press(lane, key)
    }

    /// Interrupt a lane with Escape.
    @discardableResult
    public func interrupt(_ lane: LaneSnapshot) async -> ActionResult { await press(lane, .esc) }

    /// Move a lane into its own git worktree, so two agents cannot clobber one tree.
    @discardableResult
    public func isolate(_ lane: LaneSnapshot) async -> ActionResult {
        guard let req = endpoint.laneIsolateRequest(sid: lane.sid) else {
            return ActionResult(ok: false, message: "lane fora do allowlist: \(lane.sid)")
        }
        return await post(req)
    }

    public func press(_ lane: LaneSnapshot, _ key: FleetEndpoint.LaneKey) async -> ActionResult {
        guard let req = endpoint.laneKeyRequest(sid: lane.sid, key: key) else {
            return ActionResult(ok: false, message: "lane fora do allowlist: \(lane.sid)")
        }
        let out = await post(req)
        if out.ok { refresh() }
        return out
    }

    private func post(_ request: URLRequest) async -> ActionResult {
        do {
            let (data, response) = try await session.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let serverError = (body?["error"] as? String) ?? ""
            if (200..<300).contains(code) { return .sent }
            if code == 401 { return ActionResult(ok: false, message: "Token do cockpit recusado (401).") }
            return ActionResult(ok: false, message: serverError.isEmpty ? "cockpit respondeu \(code)" : serverError)
        } catch {
            return ActionResult(ok: false, message: error.localizedDescription)
        }
    }

    /// Answer an open question with real text over the Loom socket.
    public func answer(_ lane: LaneSnapshot, text: String) {
        guard !text.isEmpty else { return }
        send(FleetEndpoint.inputFrame(sid: lane.sid, data: text + "\r"))
    }

    /// Ask the broker for a fresh roster (it also pushes on its own timer).
    public func refresh() { send(FleetEndpoint.listFrame()) }

    private func send(_ frame: String) { task?.send(.string(frame)) { _ in } }

    private func trace(_ message: String) {
        #if DEBUG
        FileHandle.standardError.write(Data("[loom] \(message)\n".utf8))
        #endif
    }

    private func startLoop() {
        loop?.cancel()
        loop = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                guard let t = self.task else { break }
                do {
                    let msg = try await t.receive()
                    if self.link != .live { self.link = .live; self.retries = 0; self.trace("live") }
                    switch msg {
                    case .string(let s): self.handle(s)
                    case .data(let d): self.handle(String(decoding: d, as: UTF8.self))
                    @unknown default: break
                    }
                } catch {
                    guard self.task === t else {
                        self.trace("error on superseded socket — ignored")
                        break
                    }
                    self.drop(error)
                    break
                }
            }
        }
    }

    /// `internal` seam for unit-testing single-lane patch frames via `@testable`.
    func handle(_ raw: String) {
        guard
            let data = raw.data(using: .utf8),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let t = obj["t"] as? String
        else { return }
        lastFrameAt = Date()

        switch t {
        case "sessions":
            guard let arr = obj["sessions"] as? [[String: Any]] else { return }
            let previous = lanes
            lanes = arr.compactMap { LaneSnapshot(loom: $0) }
            ingestLoomd(obj["loomd"] as? [String: Any], previous: previous)
            trace("sessions: \(lanes.count) lanes, \(shelf.count) on shelf, measured source: \(loomd?.mode.rawValue ?? "undeclared")")
        case "state":
            guard let sid = obj["sid"] as? String,
                  let idx = lanes.firstIndex(where: { $0.sid == sid }),
                  let merged = LaneSnapshot(loom: obj, mergingWith: lanes[idx])
            else { return }
            lanes[idx] = merged
        default:
            break
        }
    }

    private func ingestLoomd(_ block: [String: Any]?, previous: [LaneSnapshot]) {
        guard let block else { return }
        let decoded = LoomdHealth(loom: block)

        if decoded.mode == .observed {
            loomdEverObserved = true
            loomdLost.removeAll()
        } else {
            let liveSids = Set(lanes.map(\.sid))
            let missing = previous.filter { $0.confidence == .exact && !liveSids.contains($0.sid) }
            loomdLost.formUnion(missing.map(\.sid))
            loomdLost.formUnion(decoded.lost)
        }

        loomd = decoded
            .remembering(everObserved: loomdEverObserved)
            .naming(lost: loomdLost.sorted())
    }

    private func drop(_ error: Error) {
        task = nil
        if closedByCaller { trace("socket closed after disconnect — skipping reconnect"); return }
        trace("drop: \(error.localizedDescription)")
        retries += 1
        link = retries >= maxRetries
            ? .retrying(reason: error.localizedDescription, attempts: retries)
            : .reconnecting
        let delayMs = Self.nextRetryDelayMs(retries: retries)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            self?.connect()
        }
    }

    /// Pure exponential backoff capped at 10s, with no retry ceiling.
    public nonisolated static func nextRetryDelayMs(retries: Int) -> Int {
        min(10_000, 250 * (1 << min(max(retries, 1), 6)))
    }

    /// Pure explanatory message for each link state (testable without UI).
    public nonisolated static func linkDescription(_ link: Link) -> String {
        switch link {
        case .failed(let why):
            return "O broker não respondeu: \(why). Tailnet ativa? Cockpit no ar?"
        case .retrying(let reason, let attempts):
            return "O broker caiu — reconectando sozinho (tentativa \(attempts)): \(reason). Tailnet ativa? Cockpit no ar?"
        case .reconnecting:
            return "Reconectando ao broker…"
        case .connecting:
            return "Conectando ao broker…"
        case .live:
            return "Conectado, mas o broker ainda não observou nenhuma lane."
        case .idle:
            return "Sem conexão com o broker."
        }
    }
}
