import Foundation
import Testing
@testable import BeagleCore

/// Backoff and link status description invariants for `FleetStateStore`.
@Suite
struct FleetStateStoreKeepaliveTests {

    // MARK: - nextRetryDelayMs(retries:)

    @Test func retryDelayGrowsWithAttemptCount() {
        let a1 = FleetStateStore.nextRetryDelayMs(retries: 1)
        let a2 = FleetStateStore.nextRetryDelayMs(retries: 2)
        let a3 = FleetStateStore.nextRetryDelayMs(retries: 3)
        #expect(a1 < a2)
        #expect(a2 < a3)
    }

    @Test func retryDelayIsCappedAtTenSeconds() {
        let capMs = 10_000
        for r in 1...50 {
            #expect(FleetStateStore.nextRetryDelayMs(retries: r) <= capMs,
                    "retries=\(r) deve respeitar o teto de 10s")
        }
    }

    @Test func retryDelayIsNeverZero() {
        for r in 1...50 {
            #expect(FleetStateStore.nextRetryDelayMs(retries: r) > 0)
        }
    }

    @Test func retryDelaySaturatesAtCapAndNeverSignalsGiveUp() {
        let a100 = FleetStateStore.nextRetryDelayMs(retries: 100)
        let a1000 = FleetStateStore.nextRetryDelayMs(retries: 1000)
        #expect(a100 == 10_000)
        #expect(a1000 == 10_000)
        #expect(a100 > 0, "um valor <= 0 seria o cliente dizendo 'desista'")
        #expect(a1000 > 0, "um valor <= 0 seria o cliente dizendo 'desista'")
    }

    // MARK: - linkDescription(_:)

    @Test func retryingNeverClaimsPermanentStop() {
        let text = FleetStateStore.linkDescription(.retrying(reason: "timeout", attempts: 12))
        #expect(text.contains("reconectando") || text.contains("sozinho") || text.contains("caiu"),
                "o texto tem de dizer que o cliente está tentando por conta própria: \"\(text)\"")
        #expect(text != FleetStateStore.linkDescription(.failed("timeout")),
                "retrying não pode reaproveitar o texto de parada — motores diferentes, textos diferentes")
    }

    @Test func failedRemainsDistinctPermanentStopDescription() {
        let text = FleetStateStore.linkDescription(.failed("bad endpoint"))
        #expect(!text.contains("sozinho"), "endpoint mal configurado não se resolve retentando")
    }
}
