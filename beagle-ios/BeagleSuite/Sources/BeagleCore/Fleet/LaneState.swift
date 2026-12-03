import Foundation

/// What a lane is doing, as reported by the Loom broker's read-only screen peek.
/// `unknown` is a first-class case on purpose: the board must be able to say "I have not
/// observed this lane yet" instead of defaulting to a comfortable-looking `idle`.
public enum LaneState: String, Sendable, Codable, CaseIterable {
    case waiting, stuck, running, idle, exited, unknown

    /// Ranking for the Fleet board: who needs you first. Lower sorts higher.
    /// waiting (a human is the blocker) → stuck (something broke) → running → idle → the rest.
    public var urgency: Int {
        switch self {
        case .waiting: return 0
        case .stuck:   return 1
        case .running: return 2
        case .idle:    return 3
        case .exited:  return 4
        case .unknown: return 5
        }
    }

    /// Does this lane belong on the "PRECISA DE VOCÊ" shelf?
    public var needsOperator: Bool { self == .waiting || self == .stuck }

    /// The glyph half of the triple encoding (light + elevation + glyph), so state survives
    /// for an operator who cannot rely on hue alone.
    public var glyph: String {
        switch self {
        case .waiting: return "◉"
        case .stuck:   return "▲"
        case .running: return "▮"
        case .idle:    return "▪"
        case .exited:  return "◌"
        case .unknown: return "·"
        }
    }

    public var label: String {
        switch self {
        case .waiting: return "precisa de você"
        case .stuck:   return "travado"
        case .running: return "trabalhando"
        case .idle:    return "ocioso"
        case .exited:  return "encerrado"
        case .unknown: return "não observado"
        }
    }
}

/// Which agent family a lane belongs to — the hue that carries identity.
public enum LaneFamily: String, Sendable, CaseIterable {
    case claude, codex, kimi, grok, glm, minimax, cursor, repo, other

    public static func of(_ sid: String) -> LaneFamily {
        if sid.hasPrefix("claude") { return .claude }
        if sid.hasPrefix("codex") { return .codex }
        if sid.hasPrefix("kimi") { return .kimi }
        if sid.hasPrefix("grok") { return .grok }
        if sid.hasPrefix("glm") { return .glm }
        if sid.hasPrefix("minimax") { return .minimax }
        if sid.hasPrefix("cursor") { return .cursor }
        if sid == "repo" { return .repo }
        return .other
    }
}

/// How the operator can clear a `waiting` lane in one gesture.
public enum ApproveAffordance: Sendable, Equatable {
    /// A permission dialog: Enter accepts the highlighted option.
    case enterKey
    /// A `(y/n)` gate: send `y`.
    case yKey
    /// An open question — it needs a real answer typed, not a keystroke. No 1-tap approve.
    case answerNeeded

    public init(approveKey: String?) {
        switch approveKey {
        case "enter": self = .enterKey
        case "y":     self = .yKey
        default:      self = .answerNeeded
        }
    }

    /// The bytes to inject into the lane. Nil when a real answer is required — the UI must
    /// NOT offer a one-tap button it cannot honestly fulfil.
    public var injection: String? {
        switch self {
        case .enterKey: return "\r"
        case .yKey: return "y\n"
        case .answerNeeded: return nil
        }
    }

    /// The named key to press for a one-touch approval. Nil for `answerNeeded` — and the server
    /// refuses it too, so a client bug cannot press Enter at a question that wants a sentence.
    public var key: FleetEndpoint.LaneKey? {
        switch self {
        case .enterKey: return .enter
        case .yKey: return .y
        case .answerNeeded: return nil
        }
    }
}

/// Provenance of a lane's state: measured via agent protocol (JSON-RPC / Claude Code hooks via
/// loomd) vs inferred by regex over `tmux capture-pane`.
///
/// Missing wire field defaults to `inferred` — the safe floor.
public enum Confidence: String, Sendable, Codable, CaseIterable {
    /// Measured via protocol: the agent declared it and loomd recorded it.
    case exact
    /// Scraped from terminal screen (`capture-pane`).
    case inferred

    /// Provenance glyph (`●` observed, `○` declared).
    public var glyph: String {
        switch self {
        case .exact:    return "\u{25CF}"   // ●
        case .inferred: return "\u{25CB}"   // ○
        }
    }

    public var label: String {
        switch self {
        case .exact:    return "medido no protocolo"
        case .inferred: return "lido da tela"
        }
    }
}

/// Input capability declared by the server for a lane (`aceita` on the wire).
///
/// Never infer from `sid` or `LaneFamily`: `claude-1` (tail) and `claude-4` (ACP) share a prefix
/// and have opposite capabilities.
public enum LaneInputCapability: String, Sendable, Codable, Equatable {
    case redirect = "redireciona"
    case enqueue = "enfileira"
    case readOnly = "somente_leitura"
}

/// One lane as the Fleet board sees it — decoded from a Loom `sessions` entry.
public struct LaneSnapshot: Sendable, Identifiable, Equatable {
    public let sid: String
    public let title: String
    public let state: LaneState
    /// The evidence for `state`: the quoted question, dialog line, or last output line.
    public let detail: String
    /// Up to 2 opaque terminal lines for the card's peek.
    public let peek: [String]
    public let approve: ApproveAffordance
    /// The lane is sitting at a SHELL, not at an agent's input box.
    public let atShell: Bool
    /// When the broker actually observed this lane. Nil = never observed (state is a guess).
    public let observedAt: Date?
    /// Provenance of `state`: measured via protocol (loomd) or scraped from screen (LanePoller).
    public let confidence: Confidence
    /// Whether the lane has a typed RPC approval request pending (via loomd).
    public let pendingApproval: Bool
    /// Input capability declared by the server (`nil` = undeclared; offer no gesture).
    public let acceptedCapability: LaneInputCapability?
    /// Cumulative USD cost of the lane, summed on the server (loomd).
    public let usd: Double
    /// Unified diff of the proposed change awaiting approval (`nil` = none; empty degrades to `nil`).
    public let diff: String?
    /// What kind of approval is pending (`command`, `patch`, `other`), declared by the server.
    public let approvalKind: SessionStep.ApprovalKind?
    /// Last protocol event kind on this lane (`agent_message`, `tool_call`, `awaiting_approval`, …).
    public let loomdKind: String?
    /// Server-declared tmux absence (`ausente` on the wire). `nil` = older cockpit without declaration.
    public let declaredAbsent: Bool?

    public var id: String { sid }
    public var family: LaneFamily { LaneFamily.of(sid) }
    public var needsOperator: Bool { state.needsOperator }

    /// Whether the lane does not exist in tmux at all. Uses server-declared `declaredAbsent`
    /// when present, falling back to legacy prose matching only when `declaredAbsent == nil`.
    public var isAbsent: Bool {
        if let declared = declaredAbsent { return declared }
        return state == .exited && detail.localizedCaseInsensitiveContains("não existe no tmux")
    }

    /// What the card calls this lane's presence.
    public var presenceLabel: String { isAbsent ? "ausente" : state.label }

    /// Spoken/visible label for provenance.
    public var confidenceLabel: String { confidence.label }

    /// Whether an underlying tmux session exists for this lane.
    public var hasTerminal: Bool { FleetEndpoint.hasTerminal(sid) }

    /// Explanation shown in place of "Abrir lane" when supervised by protocol without a PTY.
    public var noTerminalReason: String { "sem terminal — supervisionada por protocolo" }

    /// Moving a lane into its own worktree requires the lane at rest AND at a shell.
    public var isIsolatable: Bool { (state == .idle || state == .exited) && atShell && !isAbsent }

    public init(
        sid: String, title: String, state: LaneState, detail: String = "",
        peek: [String] = [], approve: ApproveAffordance = .answerNeeded,
        atShell: Bool = false, observedAt: Date? = nil,
        confidence: Confidence = .inferred,
        pendingApproval: Bool = false,
        acceptedCapability: LaneInputCapability? = nil,
        usd: Double = 0,
        diff: String? = nil,
        approvalKind: SessionStep.ApprovalKind? = nil,
        loomdKind: String? = nil,
        declaredAbsent: Bool? = nil
    ) {
        self.sid = sid; self.title = title; self.state = state; self.detail = detail
        self.peek = peek; self.approve = approve; self.atShell = atShell
        self.observedAt = observedAt
        self.confidence = confidence
        self.pendingApproval = pendingApproval
        self.acceptedCapability = acceptedCapability
        self.usd = usd
        self.diff = diff
        self.approvalKind = approvalKind
        self.loomdKind = loomdKind
        self.declaredAbsent = declaredAbsent
    }

    /// True when the observation is too old to present as current.
    public func isStale(now: Date = Date(), toleranceSeconds: TimeInterval = 45) -> Bool {
        guard let observedAt else { return true }
        return now.timeIntervalSince(observedAt) > toleranceSeconds
    }

    /// Single wire-decoding path for both full `{t:"sessions"}` frames (`mergingWith == nil`)
    /// and incremental `{t:"state"}` patches (`mergingWith != nil`).
    public init?(loom obj: [String: Any], mergingWith previous: LaneSnapshot? = nil) {
        guard let sid = obj["sid"] as? String else { return nil }
        self.sid = sid
        self.title = (obj["title"] as? String) ?? previous?.title ?? sid
        self.state = LaneState(rawValue: (obj["state"] as? String) ?? "") ?? .unknown
        self.detail = (obj["detail"] as? String) ?? previous?.detail ?? ""
        self.peek = (obj["peek"] as? [Any])?.compactMap { $0 as? String } ?? previous?.peek ?? []
        self.approve = obj["approveKey"] == nil
            ? (previous?.approve ?? ApproveAffordance(approveKey: nil))
            : ApproveAffordance(approveKey: obj["approveKey"] as? String)
        self.atShell = (obj["atShell"] as? Bool) ?? previous?.atShell ?? false
        self.observedAt = (obj["observedAt"] as? Double)
            .flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil }
            ?? previous?.observedAt
        // Deliberate asymmetry with `acceptedCapability` below: unknown `confidence` tokens
        // preserve `previous?.confidence` rather than falsely demoting a protocol-measured lane,
        // whereas unknown `aceita` tokens degrade to `nil` so the UI never offers a revoked action.
        self.confidence = Confidence(rawValue: (obj["confidence"] as? String) ?? "")
            ?? previous?.confidence ?? .inferred
        self.pendingApproval = obj["pendingApproval"] == nil
            ? (previous?.pendingApproval ?? false)
            : !(obj["pendingApproval"] is NSNull)
        self.acceptedCapability = obj["aceita"] == nil
            ? previous?.acceptedCapability
            : (obj["aceita"] as? String).flatMap(LaneInputCapability.init(rawValue:))
        self.usd = (obj["usd"] as? Double) ?? previous?.usd ?? 0
        self.diff = obj["diff"] == nil
            ? previous?.diff
            : (obj["diff"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        self.approvalKind = obj["approvalKind"] == nil
            ? previous?.approvalKind
            : (obj["approvalKind"] as? String).flatMap(SessionStep.ApprovalKind.init(rawValue:))
        self.loomdKind = obj["loomdKind"] == nil
            ? previous?.loomdKind
            : (obj["loomdKind"] as? String)
        self.declaredAbsent = obj["ausente"] == nil
            ? previous?.declaredAbsent
            : (obj["ausente"] as? Bool)
    }
}

/// Board ordering + the shelf. Pure so it can be tested without a UI.
public enum FleetBoard {
    /// The whole roster, most-urgent first; ties broken by lane name for a stable layout.
    public static func ordered(_ lanes: [LaneSnapshot]) -> [LaneSnapshot] {
        lanes.sorted {
            $0.state.urgency != $1.state.urgency
                ? $0.state.urgency < $1.state.urgency
                : $0.sid.localizedStandardCompare($1.sid) == .orderedAscending
        }
    }

    /// The "PRECISA DE VOCÊ" shelf: only lanes actually blocked on the operator.
    public static func shelf(_ lanes: [LaneSnapshot]) -> [LaneSnapshot] {
        ordered(lanes.filter(\.needsOperator))
    }

    /// The lanes that are not asking for anything — the calm part of the board.
    public static func rest(_ lanes: [LaneSnapshot]) -> [LaneSnapshot] {
        ordered(lanes.filter { !$0.needsOperator })
    }

    /// The lane ⌘↩ should clear: the oldest observation among one-tap-approvable waiters.
    public static func oldestApprovable(_ lanes: [LaneSnapshot]) -> LaneSnapshot? {
        lanes
            .filter { $0.state == .waiting && $0.approve.injection != nil }
            .min { ($0.observedAt ?? .distantFuture) < ($1.observedAt ?? .distantFuture) }
    }
}
