import Foundation
import Testing
@testable import BeagleCore

/// Pure pong watchdog and unbounded exponential backoff helpers on `PTYClient`.
@Suite
struct PTYClientKeepaliveTests {

    // MARK: - shouldDropForPongTimeout(lastPong:now:timeoutSeconds:)

    @Test func withinPongTimeoutDoesNotDrop() {
        #expect(!PTYClient.shouldDropForPongTimeout(lastPong: 0, now: 30, timeoutSeconds: 45))
    }

    @Test func pastPongTimeoutDropsConnection() {
        #expect(PTYClient.shouldDropForPongTimeout(lastPong: 0, now: 46, timeoutSeconds: 45))
    }

    @Test func exactBoundaryDoesNotDrop() {
        #expect(!PTYClient.shouldDropForPongTimeout(lastPong: 0, now: 45, timeoutSeconds: 45))
    }

    @Test func recentPongResetsWindow() {
        #expect(!PTYClient.shouldDropForPongTimeout(lastPong: 100, now: 130, timeoutSeconds: 45))
    }

    // MARK: - nextRetryDelayMs(retries:)

    @Test func retryDelayGrowsWithAttemptCount() {
        let a1 = PTYClient.nextRetryDelayMs(retries: 1)
        let a2 = PTYClient.nextRetryDelayMs(retries: 2)
        let a3 = PTYClient.nextRetryDelayMs(retries: 3)
        #expect(a1 < a2)
        #expect(a2 < a3)
    }

    @Test func retryDelayIsCappedAtThirtySeconds() {
        let capMs = 30_000
        for r in 1...50 {
            #expect(PTYClient.nextRetryDelayMs(retries: r) <= capMs,
                    "retries=\(r) deve respeitar o teto de 30s")
        }
    }

    @Test func retryDelayIsNeverZero() {
        for r in 1...50 {
            #expect(PTYClient.nextRetryDelayMs(retries: r) > 0)
        }
    }

    @Test func retryDelaySaturatesAtCapForLargeAttemptCounts() {
        let a100 = PTYClient.nextRetryDelayMs(retries: 100)
        let a1000 = PTYClient.nextRetryDelayMs(retries: 1000)
        #expect(a100 == 30_000)
        #expect(a1000 == 30_000)
    }
}
