import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking   // URLSession/URLSessionWebSocketTask live here on non-Apple platforms
#endif
import Observation

/// One view onto a single fleet agent over the **Loom** broker (`/ws/loom`).
/// Each client owns its own multiplexed connection and `subscribe`s to exactly one lane sid,
/// demultiplexing only that sid's frames. Main-actor isolated: it feeds bytes straight into the
/// main-actor SwiftTerm view.
@MainActor
@Observable
public final class PTYClient {
    public enum State: ConnectionStateRepresentable {
        case idle, connecting, connected, reconnecting, failed(String)

        public var isConnected: Bool { self == .connected }

        public var isConnecting: Bool {
            switch self {
            case .connecting, .reconnecting:
                return true
            case .idle, .connected, .failed:
                return false
            }
        }

        public var failureMessage: String? {
            if case .failed(let message) = self { return message }
            return nil
        }

        public var truthMode: TruthMode {
            switch self {
            case .connected:
                return .observed
            case .idle:
                return .declared
            case .connecting, .reconnecting, .failed:
                return .stale
            }
        }
    }

    /// Local error for a dead socket that never throws on its own — the ping watchdog
    /// tripped instead of `receive()`.
    private enum KeepaliveError: LocalizedError {
        case pongTimeout
        var errorDescription: String? { "pong timeout — socket presumed half-open" }
    }

    public private(set) var state: State = .idle
    /// Monotonic counter bumped on every output chunk — drives unread/activity badges.
    public private(set) var activity: Int = 0

    /// Terminal title announced by the remote process (OSC 0/2).
    public var title: String?

    /// Number of terminal bell events since the last acknowledgement.
    public private(set) var bellCount: Int = 0

    public func recordBell() { bellCount += 1 }
    public func clearBells() { bellCount = 0 }
    /// Set by the view: receives raw lane output bytes (already on the main actor).
    public var onBytes: (([UInt8]) -> Void)?

    public let agent: String
    private let endpoint: FleetEndpoint
    private let session: URLSession
    private var task: URLSessionWebSocketTask?
    private var receiveLoop: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var closedByCaller = false
    private var retries = 0
    private let maxRetries = 8
    /// Last viewport we told the lane — replayed after each (re)subscribe so tmux repaints.
    private var lastCols = 0
    private var lastRows = 0

    // MARK: - Keepalive (ping/pong watchdog)

    private var pingLoop: Task<Void, Never>?
    private var lastPongAt: Date = .distantPast
    private let pingIntervalSeconds: UInt64 = 15
    private let pongTimeoutSeconds: TimeInterval = 45
    private var dropInFlight = false

    public init(agent: String, endpoint: FleetEndpoint = FleetEndpoint()) {
        self.agent = agent
        self.endpoint = endpoint
        self.session = URLSession(configuration: .default)
    }

    public func connect() {
        guard state != .connected && state != .connecting else { return }
        guard let request = endpoint.loomRequest() else {
            state = .failed("bad endpoint"); return
        }
        retryTask?.cancel(); retryTask = nil
        task?.cancel(with: .goingAway, reason: nil)
        closedByCaller = false
        dropInFlight = false
        state = (retries == 0) ? .connecting : .reconnecting
        let t = session.webSocketTask(with: request)
        task = t
        t.resume()
        sendRaw(FleetEndpoint.subscribeFrame(sid: agent))
        if lastCols > 0 && lastRows > 0 {
            sendRaw(FleetEndpoint.resizeFrame(sid: agent, cols: lastCols, rows: lastRows))
        }
        startReceiveLoop()
        startPingLoop()
    }

    private func startReceiveLoop() {
        receiveLoop?.cancel()
        receiveLoop = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                guard let t = self.task else { break }
                do {
                    let msg = try await t.receive()
                    if self.state != .connected {
                        self.state = .connected
                        self.retries = 0
                    }
                    switch msg {
                    case .string(let s): self.handleFrame(s)
                    case .data(let d): self.handleFrame(String(decoding: d, as: UTF8.self))
                    @unknown default: break
                    }
                } catch {
                    guard self.task === t else {
                        self.trace("error on superseded/closed socket — ignored")
                        break
                    }
                    self.handleDrop(error)
                    break
                }
            }
        }
    }

    private func startPingLoop() {
        pingLoop?.cancel()
        lastPongAt = Date()
        pingLoop = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(self.pingIntervalSeconds))
                guard !Task.isCancelled else { break }
                guard let t = self.task else { break }

                if PTYClient.shouldDropForPongTimeout(
                    lastPong: self.lastPongAt.timeIntervalSinceReferenceDate,
                    now: Date().timeIntervalSinceReferenceDate,
                    timeoutSeconds: self.pongTimeoutSeconds
                ) {
                    self.trace("pong watchdog expired — treating as drop")
                    self.handleDrop(KeepaliveError.pongTimeout)
                    break
                }

                t.sendPing { [weak self] error in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if let error {
                            self.trace("ping failed: \(error)")
                            self.handleDrop(error)
                        } else {
                            self.lastPongAt = Date()
                            self.retries = 0
                            self.trace("pong ok")
                        }
                    }
                }
            }
        }
    }

    /// Parse one Loom server frame and act only on those addressed to this lane's sid.
    private func handleFrame(_ raw: String) {
        guard
            let data = raw.data(using: .utf8),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let t = obj["t"] as? String
        else { return }

        switch t {
        case "scrollback", "data":
            guard (obj["sid"] as? String) == agent else { return }
            if let bytes = obj["bytes"] as? String {
                if t == "data" { activity &+= 1 }
                if activity <= 3 || t == "scrollback" { trace("\(t) \(bytes.utf8.count) bytes") }
                onBytes?([UInt8](Data(bytes.utf8)))
            }
        case "exit":
            guard (obj["sid"] as? String) == agent else { return }
            state = .failed("lane exited")
        case "error":
            if let sid = obj["sid"] as? String, sid == agent {
                state = .failed((obj["message"] as? String) ?? "loom error")
            }
        default:
            break
        }
    }

    private func handleDrop(_ error: Error) {
        guard !closedByCaller, !dropInFlight else { return }
        dropInFlight = true
        task = nil
        receiveLoop?.cancel(); receiveLoop = nil
        pingLoop?.cancel(); pingLoop = nil
        retryTask?.cancel(); retryTask = nil
        retries += 1
        state = retries >= maxRetries ? .failed(error.localizedDescription) : .reconnecting
        let delayMs = PTYClient.nextRetryDelayMs(retries: retries)
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, let self, !self.closedByCaller else { return }
            self.dropInFlight = false
            self.connect()
        }
    }

    /// Pure: has too long passed since the last pong to still trust the socket?
    nonisolated static func shouldDropForPongTimeout(
        lastPong: TimeInterval,
        now: TimeInterval,
        timeoutSeconds: TimeInterval
    ) -> Bool {
        (now - lastPong) > timeoutSeconds
    }

    /// Pure: exponential backoff with a ~30s ceiling, floor at 500ms so it never tight-loops.
    nonisolated static func nextRetryDelayMs(retries: Int) -> Int {
        let ceilingMs = 30_000
        let exponent = min(max(retries, 1), 7)
        let rawDelay = 250 * (1 << exponent)
        return min(ceilingMs, rawDelay)
    }

    private func trace(_ m: String) {
        #if DEBUG
        FileHandle.standardError.write(Data("[pty:\(agent)] \(m)\n".utf8))
        #endif
    }

    private func sendRaw(_ frame: String) {
        task?.send(.string(frame)) { _ in }
    }

    /// Keyboard/stdin → lane, wrapped in a Loom `input` frame.
    public func send(_ data: Data) {
        sendRaw(FleetEndpoint.inputFrame(sid: agent, data: String(decoding: data, as: UTF8.self)))
    }

    public func resize(cols: Int, rows: Int) {
        lastCols = cols; lastRows = rows
        sendRaw(FleetEndpoint.resizeFrame(sid: agent, cols: cols, rows: rows))
    }

    public func disconnect() {
        closedByCaller = true
        dropInFlight = false
        retryTask?.cancel(); retryTask = nil
        receiveLoop?.cancel(); receiveLoop = nil
        pingLoop?.cancel(); pingLoop = nil
        sendRaw(FleetEndpoint.unsubscribeFrame(sid: agent))
        task?.cancel(with: .goingAway, reason: nil); task = nil
        state = .idle; retries = 0
    }
}
