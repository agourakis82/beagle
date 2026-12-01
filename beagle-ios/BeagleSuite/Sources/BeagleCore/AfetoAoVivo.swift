//
//  AfetoAoVivo.swift
//  BeagleCore — o afeto que ELE registrou e o batimento de agora, para o `## Agora`.
//
//  O servidor já sabe usar `state_of_mind`, `state_of_mind_label` e `heart_rate` (linhas
//  AFETO e CORPO do `## Agora`), mas o app nunca os mandava — e a moldura mínima da persona
//  manda "partir do State of Mind que ele registrou" e "ancorar a respiração no batimento".
//
//  A regra que decide tudo aqui é RECÊNCIA, aplicada na hora do envio, não na da leitura:
//  - State of Mind só se registrado nas últimas 6 h. Um registro de anteontem dito como
//    "você mesmo registrou-se ansioso — parta disso" seria afirmar um presente que não há.
//  - Batimento só se a amostra tiver até 15 min. NUNCA a frequência de repouso: o servidor
//    apresenta `heart_rate` como âncora do momento.
//
//  Medido no servidor em 28-ago-2026: a valência sozinha não desloca a fala (efeito abaixo
//  do ruído). Por isso o rótulo dele vai junto — é o rótulo, a palavra dele, que carrega
//  sentido; a valência só dá a banda.
//

import Foundation
import Synchronization

public struct AfetoDoMomento: Sendable, Equatable {
    /// −1…1, como o HealthKit registra.
    public var valence: Double?
    /// Nomes dos rótulos do HKStateOfMind (ex.: "anxious", "calm"), como vieram.
    public var rotulos: [String]
    /// `true` para humor do dia; `false` para emoção momentânea.
    public var humorDoDia: Bool
    public var registradoEm: Date?
    public var batimentoBpm: Double?
    public var batimentoEm: Date?

    public init(valence: Double? = nil, rotulos: [String] = [], humorDoDia: Bool = false,
                registradoEm: Date? = nil, batimentoBpm: Double? = nil, batimentoEm: Date? = nil) {
        self.valence = valence
        self.rotulos = rotulos
        self.humorDoDia = humorDoDia
        self.registradoEm = registradoEm
        self.batimentoBpm = batimentoBpm
        self.batimentoEm = batimentoEm
    }
}

public enum AfetoAoVivo {
    static let janelaAfeto: TimeInterval = 6 * 60 * 60
    static let janelaBatimento: TimeInterval = 15 * 60

    private static let atual = Mutex<AfetoDoMomento?>(nil)

    /// Chamado pelo PhysioStore a cada leitura do HealthKit.
    public static func definir(_ afeto: AfetoDoMomento?) {
        atual.withLock { $0 = afeto }
    }

    /// Acrescenta ao corpo do chat só o que ainda vale `agora`.
    static func aplicar(_ body: inout [String: any Sendable], agora: Date = Date()) {
        for (chave, valor) in campos(atual.withLock { $0 }, agora: agora) {
            body[chave] = valor
        }
    }

    /// Puro: o que vai para o servidor a partir de um registro e de um instante.
    ///
    /// O rótulo vai LIMPO (só as palavras dele) e só se registrado no mesmo dia do calendário:
    /// o chão do servidor o mostra a ELE como `Vi que você mesmo se registrou "<rótulo>" hoje.`,
    /// então nem sufixo de horário nem um "hoje" falso depois da meia-noite.
    nonisolated static func campos(_ afeto: AfetoDoMomento?, agora: Date,
                                   calendario: Calendar = .current) -> [String: any Sendable] {
        guard let afeto else { return [:] }
        var out: [String: any Sendable] = [:]

        if let quando = afeto.registradoEm, agora.timeIntervalSince(quando) >= 0,
           agora.timeIntervalSince(quando) <= janelaAfeto {
            if let v = afeto.valence { out["state_of_mind"] = v }
            if calendario.isDate(quando, inSameDayAs: agora), let rotulo = rotuloParaFala(afeto) {
                out["state_of_mind_label"] = rotulo
            }
        }

        if let bpm = afeto.batimentoBpm, let quando = afeto.batimentoEm,
           agora.timeIntervalSince(quando) >= 0, agora.timeIntervalSince(quando) <= janelaBatimento,
           bpm > 20, bpm < 250 {
            out["heart_rate"] = bpm
        }
        return out
    }

    /// "ansioso, estressado" — os rótulos em pt-BR, na ordem dele, sem nada acrescentado.
    nonisolated static func rotuloParaFala(_ afeto: AfetoDoMomento) -> String? {
        let nomes = afeto.rotulos.compactMap { rotulosPT[$0.lowercased()] }
        return nomes.isEmpty ? nil : nomes.joined(separator: ", ")
    }

    /// Os 38 rótulos de HKStateOfMind.Label (SDK iOS 27), em pt-BR.
    nonisolated static let rotulosPT: [String: String] = [
        "amazed": "maravilhado", "amused": "divertido", "angry": "com raiva", "anxious": "ansioso",
        "ashamed": "envergonhado", "brave": "corajoso", "calm": "calmo", "content": "satisfeito",
        "disappointed": "decepcionado", "discouraged": "desanimado", "disgusted": "enojado",
        "embarrassed": "constrangido", "excited": "animado", "frustrated": "frustrado",
        "grateful": "grato", "guilty": "culpado", "happy": "feliz", "hopeless": "sem esperança",
        "irritated": "irritado", "jealous": "com ciúme", "joyful": "alegre", "lonely": "sozinho",
        "passionate": "apaixonado", "peaceful": "em paz", "proud": "orgulhoso", "relieved": "aliviado",
        "sad": "triste", "scared": "com medo", "stressed": "estressado", "surprised": "surpreso",
        "worried": "preocupado", "annoyed": "incomodado", "confident": "confiante", "drained": "esgotado",
        "hopeful": "esperançoso", "indifferent": "indiferente", "overwhelmed": "sobrecarregado",
        "satisfied": "realizado",
    ]
}
