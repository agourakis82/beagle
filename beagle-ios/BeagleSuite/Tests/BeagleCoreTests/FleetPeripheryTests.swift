import Foundation
import Testing
@testable import BeagleCore

/// A faixa periférica da Frota — a metade que NÃO pede decisão.
@Suite
struct FleetPeripheryTests {

    private let now = Date(timeIntervalSince1970: 1_770_000_000)

    private func lane(_ sid: String, _ state: LaneState, detail: String = "",
                      observedOffset: TimeInterval? = -5) -> LaneSnapshot {
        LaneSnapshot(sid: sid, title: sid, state: state, detail: detail,
                     observedAt: observedOffset.map { now.addingTimeInterval($0) })
    }

    // MARK: - Working lanes stay prominent; idle lanes recede

    @Test func runningAndIdleDifferInPureRowModel() {
        let running = SessionStore.peripheralRowModel(
            lane("claude-1", .running, detail: "Effecting"), now: now)
        let idle = SessionStore.peripheralRowModel(
            lane("claude-3", .idle, detail: "Effecting"), now: now)

        #expect(running.isActive)
        #expect(!idle.isActive)
        #expect(running != idle)
    }

    @Test func idleLaneOmitsPreview() {
        let row = SessionStore.peripheralRowModel(
            lane("claude-3", .idle, detail: "❯ e pq vc nao construiu....para de queimar token"),
            now: now)
        #expect(row.preview == nil)
    }

    // MARK: - Word-boundary truncation

    @Test func runningLanePreviewEndsAtWordBoundary() throws {
        let detail = "✻ Effecting… (13m 43s · ↓ 6.6k tokens) e mais um bocado de texto"
        let row = SessionStore.peripheralRowModel(
            lane("claude-1", .running, detail: detail), now: now)

        let preview = try #require(row.preview)
        #expect(preview.hasSuffix("…"), "\(preview)")
        let stem = String(preview.dropLast())
        #expect(detail.hasPrefix(stem), "a prévia não é um prefixo do detalhe: \(preview)")
        let remainder = detail.dropFirst(stem.count)
        #expect(remainder.first?.isWhitespace == true,
                "cortou no meio da palavra: …\(stem.suffix(12))|\(remainder.prefix(8))…")
        #expect(preview.count <= SessionStore.previewCharacterBudget)
    }

    @Test func shortPreviewPassesThroughIntact() {
        #expect(SessionStore.wordBoundedPreview("● N-back full") == "● N-back full")
    }

    @Test func oversizedFirstWordReturnsNilRatherThanFragment() {
        #expect(SessionStore.wordBoundedPreview(String(repeating: "x", count: 120)) == nil)
    }

    // MARK: - Age shown only when stale

    @Test func freshReadingOmitsStaleTimestamp() {
        let row = SessionStore.peripheralRowModel(
            lane("claude-1", .running, detail: "Effecting", observedOffset: -9), now: now)
        #expect(row.staleObservedAt == nil)
    }

    @Test func staleReadingExposesTimestamp() {
        let stale = lane("claude-1", .running, detail: "Effecting", observedOffset: -300)
        #expect(stale.isStale(now: now), "a fixture tem de estar vencida para o teste valer")
        #expect(SessionStore.peripheralRowModel(stale, now: now).staleObservedAt == stale.observedAt)
    }

    @Test func staleReadingReplacesPreviewWithTimestamp() {
        let stale = lane("claude-1", .running,
                         detail: "✻ Effecting… (13m 43s · ↓ 6.6k tokens)", observedOffset: -300)
        let row = SessionStore.peripheralRowModel(stale, now: now)
        #expect(row.preview == nil)
        #expect(row.staleObservedAt != nil)
    }

    @Test func neverObservedLaneUsesExplicitLabelInsteadOfInventingTimestamp() {
        let row = SessionStore.peripheralRowModel(
            lane("t560-beagle", .unknown, observedOffset: nil), now: now)
        #expect(row.staleObservedAt == nil)
        #expect(row.presenceAnomaly == "não observado")
    }

    // MARK: - Column count balancing

    @Test func fourLanesWithThreeColumnCapBalanceAsTwoPlusTwo() {
        #expect(SessionStore.peripheralColumnCount(4, maxColumns: 3) == 2)
    }

    @Test func columnCountTableMatchesBalancedLastRowRule() {
        let cases: [(Int, Int, Int)] = [
            (1, 4, 1),
            (2, 4, 2),
            (3, 4, 3),
            (4, 3, 2),
            (4, 4, 4),
            (5, 4, 3),
            (7, 4, 4),
            (9, 4, 3)
        ]
        for (count, maxColumns, expected) in cases {
            #expect(SessionStore.peripheralColumnCount(count, maxColumns: maxColumns) == expected,
                    "n=\(count), maxColumns=\(maxColumns)")
        }
    }

    @Test func zeroItemsReturnsSingleColumnWithoutCrashing() {
        #expect(SessionStore.peripheralColumnCount(0) == 1)
        #expect(SessionStore.peripheralColumnCount(0, maxColumns: 1) == 1)
    }

    @Test func requiredWidthHonorsMinimumColumnWidth() {
        for columns in 1...4 {
            let required = SessionStore.requiredWidth(columns: columns)
            let perColumn = (required - Double(columns - 1) * SessionStore.columnSpacing) / Double(columns)
            #expect(abs(perColumn - SessionStore.minimumColumnWidth) <= 0.001,
                    "columns=\(columns) espremeria a coluna abaixo do piso")
        }
        #expect(SessionStore.requiredWidth(columns: 4) > 1180 - 32)
        #expect(SessionStore.requiredWidth(columns: 3) <= 1180 - 32)
    }

    // MARK: - Presence anomaly label

    @Test func normalStatesOmitPresenceAnomaly() {
        #expect(SessionStore.peripheralRowModel(lane("a", .running, detail: "x"), now: now).presenceAnomaly == nil)
        #expect(SessionStore.peripheralRowModel(lane("b", .idle), now: now).presenceAnomaly == nil)
    }

    @Test func absentLaneSpellsOutPresenceAnomaly() {
        let missing = LaneSnapshot(sid: "grok-cli3", title: "grok-cli3", state: .exited,
                                   detail: "sessão não existe no tmux", observedAt: now)
        #expect(SessionStore.peripheralRowModel(missing, now: now).presenceAnomaly == "ausente")
    }
}
