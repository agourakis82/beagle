import Foundation
import Testing
@testable import BeagleCore

/// Recency is the whole point: nothing stale may reach the model phrased as "now".
struct AfetoAoVivoTests {
    private let agora = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("State of Mind recente vai com valência e rótulo em pt-BR com horário")
    func recentStateOfMind() {
        let afeto = AfetoDoMomento(valence: -0.5, rotulos: ["anxious", "stressed"],
                                   registradoEm: agora.addingTimeInterval(-2 * 3600))
        let campos = AfetoAoVivo.campos(afeto, agora: agora)
        #expect(campos["state_of_mind"] as? Double == -0.5)
        #expect(campos["state_of_mind_label"] as? String == "ansioso, estressado (emoção registrada há 2 h)")
    }

    @Test("State of Mind com mais de 6 h não vai")
    func staleStateOfMind() {
        let afeto = AfetoDoMomento(valence: 0.8, rotulos: ["happy"],
                                   registradoEm: agora.addingTimeInterval(-7 * 3600))
        #expect(AfetoAoVivo.campos(afeto, agora: agora).isEmpty)
    }

    @Test("Humor do dia usa a concordância certa")
    func dailyMoodWording() {
        let afeto = AfetoDoMomento(valence: 0.3, rotulos: ["calm"], humorDoDia: true,
                                   registradoEm: agora.addingTimeInterval(-30 * 60))
        #expect(AfetoAoVivo.campos(afeto, agora: agora)["state_of_mind_label"] as? String
                == "calmo (humor do dia registrado há 30 min)")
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
