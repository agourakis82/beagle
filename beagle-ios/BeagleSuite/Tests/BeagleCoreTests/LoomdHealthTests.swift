import Foundation
import Testing
@testable import BeagleCore

/// Measured `loomd` health decoded from the `sessions` frame.
@Suite
struct LoomdHealthTests {

    private func block(
        _ mode: String, lost: [String] = [], error: String? = nil, lanes: Int = 0
    ) -> [String: Any] {
        var o: [String: Any] = ["mode": mode, "lanes": lanes, "lost": lost]
        if let error { o["error"] = error }
        return o
    }

    @Test func downSourceReportsModeReasonAndLostLane() {
        let health = LoomdHealth(loom: block(
            "down",
            lost: ["loom-1"],
            error: "loomd não respondeu em 127.0.0.1:4400 dentro do pod (bloco vazio ou fora do contrato)"
        ))
        #expect(health.mode == .down)
        #expect(health.isDegraded)
        #expect(health.modeLabel == "caída")
        #expect(health.reason.contains("127.0.0.1:4400"), "\(health.reason)")
        #expect(health.lostSentence == "loom-1 saiu do board junto")
        #expect(health.headline.contains("caída"), "\(health.headline)")
        #expect(health.headline.contains("loom-1"), "\(health.headline)")
    }

    @Test func twoLostLanesUsePluralSentence() {
        let health = LoomdHealth(loom: block("down", lost: ["loom-1", "loom-2"]))
        #expect(health.lostSentence == "loom-1 · loom-2 saíram do board junto")
    }

    @Test func observedSourceNeverRendersBanner() {
        let health = LoomdHealth(loom: block("observed", lanes: 1))
        #expect(health.isHealthy)
        #expect(!health.isDegraded, "fonte ao vivo não pode desenhar faixa de queda")
        #expect(health.lostSentence == nil)
    }

    @Test func badMeasurementSpeaksEvenOnColdStart() {
        for mode in ["down", "stale"] {
            let health = LoomdHealth(loom: block(mode), everObserved: false)
            #expect(health.isDegraded, "\(mode) frio precisa aparecer")
        }
    }

    @Test func absentAlwaysSpeaks() {
        #expect(
            LoomdHealth(loom: block("absent"), everObserved: false).isDegraded,
            "pod novo com loomd ausente é o caso MAIS provável; ficar mudo nele é o pior desenho"
        )
        #expect(LoomdHealth(loom: block("absent"), everObserved: true).isDegraded)
        #expect(LoomdHealth(loom: block("absent", lost: ["loom-1"])).isDegraded)
    }

    @Test func unknownStaysQuietUnlessPreviouslyObservedOrLostNamed() {
        #expect(
            !LoomdHealth(loom: block("unknown"), everObserved: false).isDegraded,
            "cockpit sem leitor não é queda — é ausência de instrumento"
        )
        #expect(LoomdHealth(loom: block("unknown"), everObserved: true).isDegraded)
        #expect(LoomdHealth(loom: block("unknown", lost: ["loom-1"])).isDegraded)
    }

    @Test func unrecognizedModeFallsBackToUnknownNeverObserved() {
        let health = LoomdHealth(loom: block("fresquinho"), everObserved: true)
        #expect(health.mode == .unknown)
        #expect(!health.isHealthy)
        #expect(health.isDegraded)
    }

    @Test func observedAtAndReadAtClocksStaySeparate() {
        let health = LoomdHealth(loom: [
            "mode": "stale", "observedAt": 1_700_000_000_000.0, "readAt": 1_700_000_030_000.0,
        ])
        #expect(health.observedAt == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(health.readAt == Date(timeIntervalSince1970: 1_700_000_030))
        #expect(LoomdHealth(loom: block("down")).observedAt == nil)
        #expect(LoomdHealth(loom: ["mode": "down", "observedAt": 0.0]).observedAt == nil)
    }

    @Test func emptyErrorStringFallsBackToDefaultReason() {
        let health = LoomdHealth(loom: block("down", error: ""))
        #expect(health.error == nil)
        #expect(!health.reason.isEmpty)
    }
}
