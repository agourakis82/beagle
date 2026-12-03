//
//  SessionStore+Presentation.swift
//  BeagleCore
//
//  Pure presentation & formatting rules for SessionView and FleetView:
//  capability guidance, pt-BR currency formatting, turn footers, cost chips,
//  peripheral lane lines, approval cards, and session rail grouping.
//

import Foundation

@MainActor
extension SessionStore {
    // MARK: - Server-declared input capabilities

    /// Action button label derived from the lane's accepted input capability (`nil` = offer no button).
    public static func guidanceActionLabel(_ capability: LaneInputCapability?) -> String? {
        switch capability {
        case .redirect: return "GUIAR"
        case .enqueue: return "ENFILEIRAR"
        case .readOnly, nil: return nil
        }
    }

    /// Composer placeholder derived from the lane's accepted input capability (`nil` = composer absent).
    public static func composerPlaceholder(_ capability: LaneInputCapability?) -> String? {
        switch capability {
        case .redirect: return "guiar o turno em curso…"
        case .enqueue: return "enfileirar para depois deste…"
        case .readOnly, nil: return nil
        }
    }

    /// Reason why the composer is absent, distinguishing declared read-only from undeclared capability.
    public enum MissingComposerReason: Equatable {
        case readOnlyObserved
        case capabilityUnknown
    }

    public static func missingComposerReason(_ capability: LaneInputCapability?) -> MissingComposerReason? {
        switch capability {
        case .readOnly: return .readOnlyObserved
        case nil: return .capabilityUnknown
        case .redirect, .enqueue: return nil
        }
    }

    /// Distinguishes transient awaiting-declaration from a dropped broker link when `capability == nil`.
    public enum UnknownCapabilityCause: Equatable {
        case transient
        case linkDown(String)
    }

    public static func unknownCapabilityCause(link: FleetStateStore.Link?) -> UnknownCapabilityCause {
        guard let link else { return .transient }
        switch link {
        case .idle, .connecting, .live:
            return .transient
        case .reconnecting, .retrying, .failed:
            return .linkDown(FleetStateStore.linkDescription(link))
        }
    }

    // MARK: - Currency formatting (explicit pt_BR locale)

    /// Canonical USD string formatter (`pt_BR` decimal grouping + comma separator, `"US$ "` prefix).
    static func formatCurrency(_ usd: Double, fractionDigits: Int) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = fractionDigits
        formatter.maximumFractionDigits = fractionDigits
        formatter.usesGroupingSeparator = true
        guard let formatted = formatter.string(from: usd as NSNumber) else {
            let raw = String(format: "%.\(fractionDigits)f", usd)
            return "US$ " + raw.replacingOccurrences(of: ".", with: ",")
        }
        return "US$ " + formatted
    }

    // MARK: - Evidence register & turn footer

    /// Typography register for a lane's evidence text based on protocol origin rather than lane state.
    public enum EvidenceRegister: String, Sendable, Equatable, CaseIterable {
        /// Prose or question addressed to the operator (serif).
        case speech
        /// Machine output, identifier, or screen-scraped terminal chrome (monospaced).
        case machineOutput
    }

    public nonisolated static func evidenceRegister(
        loomdKind: String?, confidence: Confidence
    ) -> EvidenceRegister {
        guard confidence == .exact else { return .machineOutput }
        switch loomdKind {
        case "agent_message", "awaiting_approval", "awaiting_input": return .speech
        default: return .machineOutput
        }
    }

    public static func turnFooter(duration: TimeInterval?, usage: TurnUsage?) -> String? {
        var parts: [String] = []
        if let d = duration { parts.append(formatDuration(d)) }
        if let u = usage {
            parts.append(footerContextSummary(u.ratio))
            if u.usd > 0 { parts.append(formatCurrency(u.usd, fractionDigits: 4)) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func footerContextSummary(_ ratio: Double) -> String {
        guard ratio > 0 else { return "contexto 0%" }
        let rounded = Int((ratio * 100).rounded())
        return rounded < 1 ? "contexto < 1%" : "contexto \(rounded)%"
    }

    private static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total)s" }
        if total < 3600 { return "\(total / 60)m \(total % 60)s" }
        return "\(total / 3600)h \((total % 3600) / 60)m"
    }

    /// Cumulative lane cost formatted for chip display (`nil` when zero; `< US$ 0,01` floor).
    public static func costChipValue(_ usd: Double) -> String? {
        guard usd > 0 else { return nil }
        if usd < 0.01 { return "< " + formatCurrency(0.01, fractionDigits: 2) }
        return formatCurrency(usd, fractionDigits: 2)
    }

    /// VoiceOver cost suffix appended to lane accessibility labels (empty when zero).
    public static func accessibilityCostSuffix(_ usd: Double, isStale: Bool = false) -> String {
        guard let cost = costChipValue(usd) else { return "" }
        return isStale ? ", custo \(cost) (leitura antiga)" : ", custo \(cost)"
    }

    public static func accessibilityCostSuffix(_ lane: LaneSnapshot, now: Date = Date()) -> String {
        guard let chip = costChip(lane, now: now) else { return "" }
        return accessibilityCostSuffix(lane.usd, isStale: chip.isStale)
    }

    // MARK: - Cost chip freshness

    public struct CostChip: Equatable, Sendable {
        /// Formatted USD amount alone, without staleness suffix.
        public let value: String
        /// Full text to display (`value`, plus `staleCostBadgeSuffix` when stale).
        public let displayText: String
        /// Whether the underlying observation is stale (`LaneSnapshot.isStale`).
        public let isStale: Bool
    }

    public static let staleCostBadgeSuffix = "· antigo"

    public static func costChip(_ lane: LaneSnapshot, now: Date = Date()) -> CostChip? {
        guard let value = costChipValue(lane.usd) else { return nil }
        let stale = lane.isStale(now: now)
        return CostChip(
            value: value,
            displayText: stale ? "\(value) \(staleCostBadgeSuffix)" : value,
            isStale: stale
        )
    }

    // MARK: - Peripheral lane rows ("TRABALHANDO" band)

    public struct PeripheralLaneRowModel: Equatable, Sendable {
        /// Whether the lane is actively working (`.running`).
        public let isActive: Bool
        /// Word-bounded preview of the agent's last line (`nil` unless active and fresh).
        public let preview: String?
        /// Timestamp shown only when the observation is stale (`nil` when fresh).
        public let staleObservedAt: Date?
        /// Explicit state label only for anomalous states (`ausente`, `encerrado`, `não observado`).
        public let presenceAnomaly: String?
    }

    public nonisolated static let previewCharacterBudget = 33
    public nonisolated static let minimumColumnWidth: Double = 340
    public nonisolated static let columnSpacing: Double = 6

    public nonisolated static func requiredWidth(columns count: Int) -> Double {
        guard count > 0 else { return 0 }
        return Double(count) * minimumColumnWidth + Double(count - 1) * columnSpacing
    }

    /// Optimal column count for `count` peripheral items up to `maxColumns`, minimizing last-row orphans.
    public nonisolated static func peripheralColumnCount(_ count: Int, maxColumns: Int = 4) -> Int {
        guard count > 1 else { return 1 }
        let upper = min(max(maxColumns, 1), 4)
        guard upper >= 2 else { return 1 }
        var best = 2
        var fewestEmpty = Int.max
        for cols in 2...upper {
            let emptySlots = (cols - count % cols) % cols
            if emptySlots <= fewestEmpty {
                fewestEmpty = emptySlots
                best = cols
            }
        }
        return best
    }

    /// Truncates `text` on a word boundary within `limit` characters, or returns `nil` if the first word overflows.
    public nonisolated static func wordBoundedPreview(
        _ text: String,
        limit: Int = previewCharacterBudget
    ) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.count > limit else { return trimmed }
        let window = trimmed.prefix(limit - 1)
        guard let boundary = window.lastIndex(where: { $0.isWhitespace }) else { return nil }
        let clipped = String(window[..<boundary]).trimmingCharacters(in: .whitespaces)
        return clipped.isEmpty ? nil : clipped + "…"
    }

    public nonisolated static func peripheralRowModel(
        _ lane: LaneSnapshot,
        now: Date = Date()
    ) -> PeripheralLaneRowModel {
        let active = lane.state == .running
        let stale = lane.isStale(now: now)
        let normal = lane.state == .running || lane.state == .idle
        return PeripheralLaneRowModel(
            isActive: active,
            preview: active && !stale ? wordBoundedPreview(lane.detail) : nil,
            staleObservedAt: stale ? lane.observedAt : nil,
            presenceAnomaly: normal ? nil : lane.presenceLabel
        )
    }

    // MARK: - Approval card model

    public enum ApprovalEvidence: Equatable, Sendable {
        case diff(String)
        case text(String)
        case none
    }

    public struct CardApprovalModel: Equatable, Sendable {
        public let title: String?
        public let isReversible: Bool?
        public let evidence: ApprovalEvidence

        public var isEmpty: Bool { title == nil && evidence == .none }
    }

    public nonisolated static func cardApprovalModel(_ lane: LaneSnapshot) -> CardApprovalModel {
        let evidence: ApprovalEvidence
        if let d = lane.diff, !d.isEmpty {
            evidence = .diff(d)
        } else if !lane.detail.isEmpty {
            evidence = .text(lane.detail)
        } else {
            evidence = .none
        }
        return CardApprovalModel(
            title: lane.approvalKind.map { "O agente quer \($0.label)" },
            isReversible: lane.approvalKind?.reversible,
            evidence: evidence
        )
    }

    // MARK: - Single approval action surface invariant

    public static func approvalPromptCount(_ steps: [SessionStep]) -> Int {
        steps.filter { if case .approval = $0 { return true }; return false }.count
    }
}

// MARK: - Session lane rail grouping

public extension SessionStore {
    static func railGroups(
        roster: [String],
        lanes: [LaneSnapshot]
    ) -> (needsAttention: [String], others: [String]) {
        let bySid = Dictionary(uniqueKeysWithValues: lanes.map { ($0.sid, $0) })
        let observed = roster.compactMap { bySid[$0] }
        let unobserved = roster.filter { bySid[$0] == nil }
        let needsAttention = FleetBoard.shelf(observed).map(\.sid)
        let others = FleetBoard.rest(observed).map(\.sid) + unobserved
        return (needsAttention, others)
    }
}
