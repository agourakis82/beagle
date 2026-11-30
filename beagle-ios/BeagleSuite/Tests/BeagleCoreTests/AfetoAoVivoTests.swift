import Foundation
import Testing
@testable import BeagleCore

/// Recency is the whole point: nothing stale may reach the model phrased as "now".
struct AfetoAoVivoTests {
    /// 2027-01-15 12:00 UTC — midday, so ±6 h stays on the same UTC day unless a test crosses it.
    private let agora = Date(timeIntervalSince1970: 1_800_014_400)
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    @Test("State of Mind recente vai com valência e rótulo limpo em pt-BR")
    func recentStateOfMind() {
        let afeto = AfetoDoMomento(valence: -0.5, rotulos: ["anxious", "stressed"],
                                   registradoEm: agora.addingTimeInterval(-2 * 3600))
        let campos = AfetoAoVivo.campos(afeto, agora: agora, calendario: utc)
        #expect(campos["state_of_mind"] as? Double == -0.5)
        // Shown to him by the server floor as `…se registrou "<label>" hoje.` — words only.
        #expect(campos["state_of_mind_label"] as? String == "ansioso, estressado")
    }

    @Test("State of Mind com mais de 6 h não vai")
    func staleStateOfMind() {
        let afeto = AfetoDoMomento(valence: 0.8, rotulos: ["happy"],
                                   registradoEm: agora.addingTimeInterval(-7 * 3600))
        #expect(AfetoAoVivo.campos(afeto, agora: agora, calendario: utc).isEmpty)
    }

    @Test("Registro de ontem (dentro de 6 h) manda a valência, mas não o rótulo — o chão diz \"hoje\"")
    func labelNeverCrossesMidnight() {
        let logoAposMeiaNoite = Date(timeIntervalSince1970: 1_799_974_800) // 2027-01-15 01:00 UTC
        let antesDaMeiaNoite = logoAposMeiaNoite.addingTimeInterval(-2 * 3600) // 2027-01-14 23:00 UTC
        let afeto = AfetoDoMomento(valence: 0.3, rotulos: ["calm"], registradoEm: antesDaMeiaNoite)
        let campos = AfetoAoVivo.campos(afeto, agora: logoAposMeiaNoite, calendario: utc)
        #expect(campos["state_of_mind"] as? Double == 0.3)
        #expect(campos["state_of_mind_label"] == nil)
    }

    @Test("Batimento só com amostra de até 15 min e valor plausível")
    func heartRateRecency() {
        let fresco = AfetoDoMomento(batimentoBpm: 88, batimentoEm: agora.addingTimeInterval(-5 * 60))
        #expect(AfetoAoVivo.campos(fresco, agora: agora)["heart_rate"] as? Double == 88)
        let velho = AfetoDoMomento(batimentoBpm: 88, batimentoEm: agora.addingTimeInterval(-20 * 60))
        #expect(AfetoAoVivo.campos(velho, agora: agora)["heart_rate"] == nil)
        let absurdo = AfetoDoMomento(batimentoBpm: 400, batimentoEm: agora)
        #expect(AfetoAoVivo.campos(absurdo, agora: agora)["heart_rate"] == nil)
    }

    @Test("Sem horário, nada vai; rótulos desconhecidos não viram texto")
    func missingDataNeverInvented() {
        #expect(AfetoAoVivo.campos(AfetoDoMomento(valence: 0.5, rotulos: ["happy"]), agora: agora).isEmpty)
        #expect(AfetoAoVivo.campos(AfetoDoMomento(batimentoBpm: 70), agora: agora).isEmpty)
        let desconhecido = AfetoDoMomento(valence: 0.1, rotulos: ["something-new"],
                                          registradoEm: agora.addingTimeInterval(-60))
        let campos = AfetoAoVivo.campos(desconhecido, agora: agora)
        #expect(campos["state_of_mind"] as? Double == 0.1)
        #expect(campos["state_of_mind_label"] == nil)
        #expect(AfetoAoVivo.campos(nil, agora: agora).isEmpty)
    }

    @Test("Os 38 rótulos do SDK têm tradução")
    func allLabelsTranslated() {
        #expect(AfetoAoVivo.rotulosPT.count == 38)
    }
}
