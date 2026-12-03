import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Observation

/// One protocol step in a lane's session timeline.
public enum SessionStep: Sendable, Equatable, Identifiable {
    /// Operator prompt.
    case prompt(id: Int, text: String, at: Date)
    /// Agent message response.
    case message(id: Int, text: String, at: Date)
    /// Executed tool call / result summary.
    case tool(id: Int, name: String, detail: String, at: Date)
    /// Proposed change in unified diff format.
    case diff(id: Int, patch: String, at: Date)
    /// Agent paused awaiting operator approval (`diff` may be embedded directly on ACP lanes).
    case approval(id: Int, kind: ApprovalKind, detail: String, diff: String? = nil, at: Date)
    /// First-class error surfaced in the timeline.
    case failure(id: Int, text: String, at: Date)
    /// Token context window and USD cost snapshot (folded into the turn footer rather than rendered as a step).
    case usage(id: Int, contextUsed: Int, contextLimit: Int, usd: Double, at: Date)

    public enum ApprovalKind: String, Sendable, Codable {
        case command, patch, other

        public var label: String {
            switch self {
            case .command: return "rodar um comando"
            case .patch: return "aplicar uma mudança"
            case .other: return "seguir"
            }
        }
        /// Patch approvals can be reverted via git; command executions cannot.
        public var reversible: Bool { self == .patch }
    }

    public var id: Int {
        switch self {
        case .prompt(let i, _, _), .message(let i, _, _), .tool(let i, _, _, _),
             .diff(let i, _, _), .approval(let i, _, _, _, _), .failure(let i, _, _),
             .usage(let i, _, _, _, _):
            return i
        }
    }

    public var at: Date {
        switch self {
        case .prompt(_, _, let t), .message(_, _, let t), .diff(_, _, let t),
             .failure(_, _, let t), .tool(_, _, _, let t), .approval(_, _, _, _, let t),
             .usage(_, _, _, _, let t):
            return t
        }
    }

    /// Extracted usage metrics when this step is a `.usage` event.
    public var usageMetrics: TurnUsage? {
        guard case .usage(_, let used, let limit, let usd, _) = self else { return nil }
        return TurnUsage(contextUsed: used, contextLimit: limit, usd: usd)
    }

    /// Whether this step was authored by the operator.
    public var isOperator: Bool { if case .prompt = self { return true }; return false }

    /// Whether this step renders as a conversation item (usage steps fold into the turn footer).
    public var isRenderable: Bool {
        if case .usage = self { return false }
        return true
    }
}

/// Token context and USD cost snapshot for a session turn.
public struct TurnUsage: Sendable, Equatable {
    public let contextUsed: Int
    public let contextLimit: Int
    public let usd: Double

    public var ratio: Double {
        contextLimit > 0 ? Double(contextUsed) / Double(contextLimit) : 0
    }

    public init(contextUsed: Int, contextLimit: Int, usd: Double) {
        self.contextUsed = contextUsed
        self.contextLimit = contextLimit
        self.usd = usd
    }
}

/// A grouped conversation turn: one operator prompt and all agent steps produced for it.
public struct SessionTurn: Identifiable, Sendable {
    /// Sequence ID of the first step — stable and monotonic.
    public let id: Int
    public let steps: [SessionStep]

    public init(id: Int, steps: [SessionStep]) {
        self.id = id
        self.steps = steps
    }

    public var prompt: String? {
        for step in steps { if case .prompt(_, let text, _) = step { return text } }
        return nil
    }

    public var startedAt: Date { steps.first?.at ?? Date() }
    public var endedAt: Date { steps.last?.at ?? Date() }

    /// Elapsed turn duration, or `nil` while the turn is still in progress.
    public func duration(completed: Bool) -> TimeInterval? {
        completed ? endedAt.timeIntervalSince(startedAt) : nil
    }

    public var hasDiff: Bool {
        steps.contains { if case .diff = $0 { return true }; return false }
    }

    public var requiresApproval: Bool {
        steps.contains { if case .approval = $0 { return true }; return false }
    }

    /// Latest usage snapshot for this turn (monotonic context, last non-zero USD).
    public var usage: TurnUsage? {
        var latest: TurnUsage?
        for step in steps {
            if let metrics = step.usageMetrics {
                let finalUsd = metrics.usd > 0 ? metrics.usd : (latest?.usd ?? 0)
                latest = TurnUsage(
                    contextUsed: metrics.contextUsed,
                    contextLimit: metrics.contextLimit,
                    usd: finalUsd
                )
            }
        }
        return latest
    }

    /// Groups a flat list of `SessionStep`s into turns delimited by operator prompts.
    public static func group(_ steps: [SessionStep]) -> [SessionTurn] {
        var turns: [SessionTurn] = []
        var current: [SessionStep] = []
        for step in steps {
            if step.isOperator, !current.isEmpty {
                turns.append(SessionTurn(id: current[0].id, steps: current))
                current = []
            }
            current.append(step)
        }
        if !current.isEmpty {
            turns.append(SessionTurn(id: current[0].id, steps: current))
        }
        return turns
    }
}

/// Raw protocol event returned by `/api/mobile/v1/lanes/<sid>/turns`.
public struct LoomTurnEvent: Decodable, Sendable {
    public let seq: Int
    public let tsMs: Double
    public let lane: String
    public let kind: String
    public let text: String?
    public let detail: String?
    public let diff: String?
    public let tool: String?
    public let approvalKind: SessionStep.ApprovalKind?

    enum CodingKeys: String, CodingKey {
        case seq, lane, kind, text, detail, diff, tool
        case tsMs = "ts_ms"
        case approvalKind = "approval_kind"
    }

    public var at: Date { Date(timeIntervalSince1970: tsMs / 1000) }
}

@MainActor
@Observable
public final class SessionStore {
    public enum Link: ConnectionStateRepresentable {
        case idle, live, failed(String)

        public var isConnected: Bool { self == .live }
        public var isConnecting: Bool { false }
        public var failureMessage: String? {
            if case .failed(let message) = self { return message }
            return nil
        }
        public var truthMode: TruthMode {
            switch self {
            case .live: return .observed
            case .idle: return .declared
            case .failed: return .stale
            }
        }
    }

    public private(set) var lane: String
    public private(set) var steps: [SessionStep] = []
    /// Grouped conversation turns derived from `steps`.
    public var turns: [SessionTurn] { SessionTurn.group(steps) }

    /// Coalesced partial message currently streaming on the active turn.
    public private(set) var streaming: String?
    public private(set) var link: Link = .idle
    public private(set) var isSending = false
    /// Server refusal / error message, verbatim.
    public private(set) var note: String?
    public private(set) var lastPollAt: Date?

    /// Monotonic highest `seq` cursor observed so far.
    public private(set) var cursor = 0
    private let endpoint: FleetEndpoint
    private let session: URLSession
    private var loop: Task<Void, Never>?
    private let pollInterval: Duration = .milliseconds(900)

    public init(lane: String, endpoint: FleetEndpoint = FleetEndpoint(), session: URLSession = .shared) {
        self.lane = lane
        self.endpoint = endpoint
        self.session = session
    }

    /// Static fixture store for snapshots and unit tests (never opens network requests).
    public static func fixture(lane: String, steps: [SessionStep], streaming: String? = nil,
                               link: Link = .live, note: String? = nil) -> SessionStore {
        let s = SessionStore(lane: lane)
        s.steps = steps
        s.streaming = streaming
        s.link = link
        s.note = note
        s.lastPollAt = Date()
        s.isFixture = true
        return s
    }
    private var isFixture = false

    public func start() {
        guard !isFixture, loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.poll()
                try? await Task.sleep(for: self?.pollInterval ?? .milliseconds(900))
            }
        }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
    }

    public func poll() async {
        guard let req = endpoint.laneTurnsRequest(sid: lane, since: cursor) else {
            link = .failed("lane inválida: \(lane)")
            return
        }
        do {
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                link = .failed(Self.serverErrorMessage(data) ?? "HTTP \(code)")
                return
            }
            let env = try JSONDecoder().decode(Envelope.self, from: data)
            apply(env.data)
            link = .live
            lastPollAt = Date()
        } catch {
            link = .failed(error.localizedDescription)
        }
    }

    /// Applies a decoded poll page to the local cursor and step list.
    public func apply(_ page: Page) {
        cursor = max(cursor, page.cursor)
        streaming = page.streaming
        isTurnActive = page.isTurnRunning ?? (page.streaming != nil)
        for e in page.events {
            guard let step = Self.step(from: e) else { continue }
            if steps.contains(where: { $0.id == step.id }) { continue }
            steps.append(step)
        }
    }

    /// Translates a raw `LoomTurnEvent` into a renderable or usage `SessionStep`.
    public static func step(from event: LoomTurnEvent) -> SessionStep? {
        let body = event.text ?? event.detail ?? ""
        switch event.kind {
        case "user_prompt":
            return .prompt(id: event.seq, text: body, at: event.at)
        case "agent_message":
            return .message(id: event.seq, text: body, at: event.at)
        case "diff_proposed":
            guard let d = event.diff, !d.isEmpty else { return nil }
            return .diff(id: event.seq, patch: d, at: event.at)
        case "awaiting_approval":
            return .approval(id: event.seq, kind: event.approvalKind ?? .other, detail: body,
                             diff: event.diff, at: event.at)
        case "error":
            return .failure(id: event.seq, text: body.isEmpty ? "erro sem descrição" : body, at: event.at)
        case "tool_call", "tool_result":
            return .tool(id: event.seq, name: event.tool ?? "ferramenta", detail: body, at: event.at)
        case "usage":
            guard let u = Self.parseUsage(from: event.detail ?? "") else { return nil }
            return .usage(id: event.seq, contextUsed: u.used, contextLimit: u.limit, usd: u.usd, at: event.at)
        case "turn_started", "turn_ended", "session_started", "session_ended",
             "idle", "approval_answered", "unknown", "delta":
            return nil
        default:
            return nil
        }
    }

    /// Parses `"contexto 38718/1000000 · USD 0.3728"` written by `loomd` in `from_acp_update`.
    static func parseUsage(from detail: String) -> (used: Int, limit: Int, usd: Double)? {
        let nums = detail.split(whereSeparator: { !"0123456789.".contains($0) })
        guard nums.count >= 3,
              let used = Int(nums[0]), let limit = Int(nums[1]), let usd = Double(nums[2])
        else { return nil }
        return (used, limit, usd)
    }

    // MARK: - Actions

    @discardableResult
    public func send(_ text: String) async -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !isSending else { return false }
        guard let req = endpoint.lanePromptRequest(sid: lane, text: t) else {
            note = "lane inválida: \(lane)"
            return false
        }
        isSending = true
        note = nil
        defer { isSending = false }
        do {
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                note = Self.serverErrorMessage(data) ?? "o cockpit recusou (HTTP \(code))"
                return false
            }
            await poll()
            return true
        } catch {
            note = error.localizedDescription
            return false
        }
    }

    /// Whether a turn is actively running according to the server.
    public private(set) var isTurnActive = false

    /// Interrupts the active turn (`interrupt: true`) or steers it with `text` (`interrupt: false`).
    @discardableResult
    public func controlTurn(interrupt: Bool, text: String = "") async -> Bool {
        guard let req = endpoint.laneTurnRequest(sid: lane, interrupt: interrupt, text: text) else { return false }
        isSending = true
        note = nil
        defer { isSending = false }
        do {
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                note = Self.serverErrorMessage(data) ?? "o cockpit recusou (HTTP \(code))"
                return false
            }
            await poll()
            return true
        } catch {
            note = error.localizedDescription
            return false
        }
    }

    /// Answers a pending approval request (`allow: true` or `false`).
    @discardableResult
    public func approve(_ allow: Bool) async -> Bool {
        guard let req = endpoint.laneApproveRequest(sid: lane, allow: allow) else { return false }
        isSending = true
        note = nil
        defer { isSending = false }
        do {
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                note = Self.serverErrorMessage(data) ?? "o cockpit recusou (HTTP \(code))"
                return false
            }
            await poll()
            return true
        } catch {
            note = error.localizedDescription
            return false
        }
    }

    static func serverErrorMessage(_ data: Data) -> String? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (o["error"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    // MARK: - Wire page

    public struct Page: Decodable, Sendable {
        public let lane: String
        public let since: Int
        public let cursor: Int
        public let events: [LoomTurnEvent]
        public let streaming: String?
        public let isTurnRunning: Bool?

        enum CodingKeys: String, CodingKey {
            case lane, since, cursor, events, streaming
            case isTurnRunning = "turnRunning"
        }
    }
    struct Envelope: Decodable { let ok: Bool; let data: Page }
}
