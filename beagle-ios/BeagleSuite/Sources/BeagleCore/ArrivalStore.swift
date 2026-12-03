//
//  ArrivalStore.swift
//  BeagleCore — o que ele deixou enquanto você não estava
//
//  Item 7 do desenho de presença (2026-08-02): "quando há material, ao abrir o
//  app ele JÁ disse algo".
//
//  A PAREDE É ESTRUTURAL, não visual. Este texto vive num tipo PRÓPRIO e nunca
//  toca `ConversationStore.messages` — é impossível ele virar turno de conversa
//  por acidente, porque não existe caminho de código que o coloque lá. O
//  desenho pede que a síntese "nunca vaze para a conversa"; uma flag booleana
//  numa mensagem seria uma promessa, um tipo separado é uma garantia.
//
//  Mesmo padrão que a camada de presença já usa em ChatScreen: texto de origem
//  diferente mora fora da lista de mensagens.
//

import Foundation
import Observation

@Observable
@MainActor
public final class ArrivalStore {
    /// O que aparece na chegada: só o Elevator. Curto de propósito.
    public private(set) var summaryText: String = ""
    /// A síntese inteira, para quem quiser ler o resto.
    public private(set) var fullText: String = ""
    public var hasMore: Bool { fullText.count > summaryText.count + 40 }
    public private(set) var isLoading: Bool = false
    /// O servidor disse que não há material bastante. NÃO é erro — é o companion
    /// se recusando a sintetizar do nada, que é o invariante que mais importa aqui.
    public private(set) var isInsufficient: Bool = false

    private let client: BeagleClient
    private var hasFetchedThisSession = false

    private static let seenAtKey = "beagle.chegada.vista.em"

    public init(client: BeagleClient = .shared) {
        self.client = client
    }

    public var hasContent: Bool { !summaryText.isEmpty && !isInsufficient }

    /// Uma vez por sessão, e no máximo uma por dia.
    ///
    /// Sem o teto diário ele abriria o app dez vezes e leria a mesma síntese dez
    /// vezes — e o que era presença viraria repetição. Uma vez por dia é o
    /// ritmo de algo que foi DEIXADO, não de uma notificação.
    public func fetchIfDue() async {
        guard !hasFetchedThisSession, !isLoading else { return }
        guard NetworkMonitor.shared.isOnline else { return }
        if let seenAt = UserDefaults.standard.object(forKey: Self.seenAtKey) as? Date,
           Calendar.current.isDateInToday(seenAt) { return }
        hasFetchedThisSession = true
        isLoading = true
        defer { isLoading = false }

        let result = await client.arrivalSynthesis(windowDays: 3)
        guard let synthesis = result.value else { return }
        if synthesis.isInsufficient {
            isInsufficient = true
            return
        }
        let cleaned = synthesis.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        fullText = cleaned
        summaryText = Self.extractElevatorSection(cleaned)
        UserDefaults.standard.set(Date(), forKey: Self.seenAtKey)
    }

    /// A síntese vem em cinco seções (Elevator, Espinha, O que você circula,
    /// Perguntas abertas, Próximo movimento) — cerca de 11 mil caracteres.
    ///
    /// A chegada mostra SÓ o Elevator, que é a versão curta por desenho (~900
    /// chars). Despejar as cinco no topo do chat foi o que ele viu ao abrir o
    /// app: um muro de texto antes de ter perguntado qualquer coisa. "Ele já
    /// disse algo" é UMA coisa dita, não um ensaio.
    nonisolated static func extractElevatorSection(_ full: String) -> String {
        let lines = full.components(separatedBy: "\n")
        var bodyLines: [String] = []
        var insideFirstSection = false
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("## ") {
                if insideFirstSection { break } // chegou na segunda seção
                insideFirstSection = true
                continue // o título não entra: quem lê já sabe que é ele
            }
            if insideFirstSection { bodyLines.append(line) }
        }
        let body = bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        // Sem seções (formato mudou): cai para o primeiro parágrafo, nunca para o texto inteiro.
        if body.isEmpty {
            return full.components(separatedBy: "\n\n").first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? full
        }
        return body
    }

    /// A primeira linha da seção "Próximo movimento" — o que a faixa da chegada oferece
    /// como ação. nil quando a síntese não traz essa seção.
    public var nextMove: String? { Self.nextMove(fullText) }

    /// A síntese inteira para a folha de leitura, com os nomes internos do template
    /// ("Elevator", "Espinha") trocados por títulos que fazem sentido para quem lê.
    public var readingText: String { Self.formatForReading(fullText) }

    nonisolated static func nextMove(_ full: String) -> String? {
        var insideSection = false
        for line in full.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("## ") {
                if insideSection { break }
                insideSection = trimmed.dropFirst(3).lowercased().hasPrefix("próximo movimento")
                continue
            }
            guard insideSection, !trimmed.isEmpty else { continue }
            let withoutBullet = trimmed.replacingOccurrences(
                of: #"^([-*•]|\d+[.)])\s+"#, with: "", options: .regularExpression
            )
            let cleaned = withoutBullet.replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: .whitespaces)
            return cleaned.isEmpty ? nil : cleaned
        }
        return nil
    }

    private nonisolated static let readingSectionTitles: [String: String] = [
        "elevator": "Em uma frase",
        "espinha": "Os fios"
    ]

    nonisolated static func formatForReading(_ full: String) -> String {
        full.components(separatedBy: "\n").map { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("## ") else { return line }
            let title = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
            guard let replacement = readingSectionTitles[title.lowercased()] else { return line }
            return "## \(replacement)"
        }.joined(separator: "\n")
    }

    /// Só para `--demo-arrival` (UI tests e capturas): mostra uma síntese local sem rede e
    /// sem gravar o "visto hoje".
    public func seedForPreview(_ full: String) {
        hasFetchedThisSession = true
        fullText = full
        summaryText = Self.extractElevatorSection(full)
    }

    /// Ele leu (ou fechou). Some até amanhã — nunca volta na mesma sessão.
    public func dismiss() {
        summaryText = ""
        fullText = ""
        UserDefaults.standard.set(Date(), forKey: Self.seenAtKey)
    }
}
