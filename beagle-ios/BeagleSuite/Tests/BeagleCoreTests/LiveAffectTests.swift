import Foundation
import Testing
@testable import BeagleCore

/// Recency is the whole point: nothing stale may reach the model phrased as "now".
struct LiveAffectTests {
    /// 2027-01-15 12:00 UTC — midday, so ±6 h stays on the same UTC day unless a test crosses it.
    private let now = Date(timeIntervalSince1970: 1_800_014_400)
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    @Test("State of Mind recente vai com valência e rótulo limpo em pt-BR")
    func recentStateOfMind() {
        let affect = MomentAffect(valence: -0.5, labels: ["anxious", "stressed"],
                                  recordedAt: now.addingTimeInterval(-2 * 3600))
        let fields = LiveAffect.fields(affect, now: now, calendar: utc)
        #expect(fields["state_of_mind"] as? Double == -0.5)
        // Shown to him by the server floor as `…se registrou "<label>" hoje.` — words only.
        #expect(fields["state_of_mind_label"] as? String == "ansioso, estressado")
    }

    @Test("State of Mind com mais de 6 h não vai")
    func staleStateOfMind() {
        let affect = MomentAffect(valence: 0.8, labels: ["happy"],
                                  recordedAt: now.addingTimeInterval(-7 * 3600))
        #expect(LiveAffect.fields(affect, now: now, calendar: utc).isEmpty)
    }

    @Test("Registro de ontem (dentro de 6 h) manda a valência, mas não o rótulo — o chão diz \"hoje\"")
    func labelNeverCrossesMidnight() {
        let justAfterMidnight = Date(timeIntervalSince1970: 1_799_974_800) // 2027-01-15 01:00 UTC
        let beforeMidnight = justAfterMidnight.addingTimeInterval(-2 * 3600) // 2027-01-14 23:00 UTC
        let affect = MomentAffect(valence: 0.3, labels: ["calm"], recordedAt: beforeMidnight)
        let fields = LiveAffect.fields(affect, now: justAfterMidnight, calendar: utc)
        #expect(fields["state_of_mind"] as? Double == 0.3)
        #expect(fields["state_of_mind_label"] == nil)
    }

    @Test("Batimento só com amostra de até 15 min e valor plausível")
    func heartRateRecency() {
        let fresh = MomentAffect(heartRateBPM: 88, heartRateRecordedAt: now.addingTimeInterval(-5 * 60))
        #expect(LiveAffect.fields(fresh, now: now)["heart_rate"] as? Double == 88)
        let stale = MomentAffect(heartRateBPM: 88, heartRateRecordedAt: now.addingTimeInterval(-20 * 60))
        #expect(LiveAffect.fields(stale, now: now)["heart_rate"] == nil)
        let implausible = MomentAffect(heartRateBPM: 400, heartRateRecordedAt: now)
        #expect(LiveAffect.fields(implausible, now: now)["heart_rate"] == nil)
    }

    @Test("Sem horário, nada vai; rótulos desconhecidos não viram texto")
    func missingDataNeverInvented() {
        #expect(LiveAffect.fields(MomentAffect(valence: 0.5, labels: ["happy"]), now: now).isEmpty)
        #expect(LiveAffect.fields(MomentAffect(heartRateBPM: 70), now: now).isEmpty)
        let unknown = MomentAffect(valence: 0.1, labels: ["something-new"],
                                   recordedAt: now.addingTimeInterval(-60))
        let fields = LiveAffect.fields(unknown, now: now)
        #expect(fields["state_of_mind"] as? Double == 0.1)
        #expect(fields["state_of_mind_label"] == nil)
        #expect(LiveAffect.fields(nil, now: now).isEmpty)
    }

    @Test("Os 38 rótulos do SDK têm tradução")
    func allLabelsTranslated() {
        #expect(LiveAffect.portugueseLabels.count == 38)
    }
}
