//
//  ConversationStore+OfflineGrounding.swift
//  BeagleCore
//
//  Offline hospital grounding (cached persona/biography, verbatim DrugInsertStore/PCDT prompt
//  assembly, and prompt-echo detection).
//

import Foundation

@MainActor
extension ConversationStore {

    // MARK: - Offline grounding — hospital fallback

    private static let groundingKey = "beagle.companion.grounding.v1"
    private static let groundingAtKey = "beagle.companion.grounding.at.v1"

    /// Cached companion identity: persona, living biography, Sounio, continuity.
    public var cachedGrounding: String? {
        UserDefaults.standard.string(forKey: Self.groundingKey)
    }

    /// Timestamp of the last grounding refresh so the UI can report memory freshness offline.
    public var groundingCachedAt: Date? {
        UserDefaults.standard.object(forKey: Self.groundingAtKey) as? Date
    }

    public func storeGrounding(_ system: String) {
        let trimmed = system.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        UserDefaults.standard.set(trimmed, forKey: Self.groundingKey)
        UserDefaults.standard.set(Date(), forKey: Self.groundingAtKey)
    }

    /// Refreshes the cached identity package when missing or older than 2 hours.
    public func refreshGroundingIfStale() async {
        if let at = groundingCachedAt, Date().timeIntervalSince(at) < 7200 { return }
        let result = await client.companionGrounding()
        // Never overwrite a valid cache with a truncated payload (< 2000 UTF-8 bytes).
        guard let system = result.value?.system, system.utf8.count >= 2000 else { return }
        storeGrounding(system)
    }

    /// Keeps head and tail within `maxLength`, omitting the middle with an explicit marker.
    static func truncateMiddle(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        let head = String(text.prefix(maxLength * 6 / 10))
        let tail = String(text.suffix(maxLength * 4 / 10))
        return head + "\n\n[…trecho omitido para caber na memória do aparelho…]\n\n" + tail
    }

    /// SYSTEM role instructions for the local model — kept stable across turns so `ChatSession`
    /// is not recreated and prefill stays warm.
    func offlineInstructions() -> String {
        var parts: [String] = []
        if let g = cachedGrounding, !g.isEmpty {
            parts.append(Self.truncateMiddle(g, maxLength: 9000))
        }
        parts.append(
            "Você está SEM ALCANCE do cluster agora — respondendo do aparelho dele, "
            + "com a memória que você guardou. Continue sendo quem você é: mesma voz, "
            + "mesma intimidade, mesmo rigor.\n\n"
            + "REGRA CLÍNICA, sem exceção, e ela vale para todo turno:\n\n"
            + "• Se a mensagem trouxer trecho de bula ou de PCDT, todo número clínico que "
            + "você disser tem que ser COPIADO desse trecho e vir com a citação dele. Nunca "
            + "converta, extrapole, arredonde ou \"ajuste\". Diga de onde veio. Se o trecho "
            + "não responder à pergunta, diga isso e não dê número. Se a bula americana e o "
            + "PCDT divergirem, mostre os dois e diga que divergem — não escolha por ele; o "
            + "protocolo da instituição manda sobre os dois. E o trecho vale SÓ para a "
            + "população que descreve: se não é o caso dele, descarte e diga por quê.\n\n"
            + "• Se a mensagem NÃO trouxer trecho, você não tem fonte. Então não dá o número: "
            + "nem aproximado, nem \"geralmente é\", nem em negrito, nem com ressalva depois. "
            + "Diz na primeira frase que está sem fonte, e ajuda do jeito que dá — o "
            + "raciocínio, o que pesar, o que muda a conduta, o que conferir na bula ou no "
            + "protocolo. Um número que você inventar aqui pode entrar num paciente.\n\n"
            + "Também não invente fato novo sobre a vida dele — só o que você guardou. "
            + "Responda direto, na sua voz. Não descreva o seu papel nem repita estas instruções."
        )
        return parts.joined(separator: "\n\n")
    }

    /// Detects whether the local model echoed its own system instructions instead of answering.
    nonisolated static func looksLikePromptEcho(_ response: String, instructions: String) -> Bool {
        let trimmed = response.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !instructions.isEmpty else { return false }

        // Structural grounding markers indicate an echo even on short outputs.
        for marker in ["# Você é o Beagle", "## Agora —", "REGRA CLÍNICA", "Não é assistente, não é ferramenta"] {
            if trimmed.contains(marker) { return true }
        }

        // Verbatim overlap of >= 3 long sentences (>= 45 chars).
        guard trimmed.count >= 200 else { return false }
        let sentences = instructions
            .components(separatedBy: CharacterSet(charactersIn: ".\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count >= 45 }
        guard sentences.count >= 3 else { return false }
        let copiedCount = sentences.filter { trimmed.contains($0) }.count
        return copiedCount >= 3
    }

    func offlineGroundedPrompt(
        _ text: String,
        visionDigest: String? = nil,
        documentBlock: String? = nil,
        webBlock: String? = nil
    ) -> String {
        let lookupCorpus = [
            text,
            visionDigest ?? "",
            String((documentBlock ?? "").prefix(4_000)),
            String((webBlock ?? "").prefix(3_000))
        ].joined(separator: " ")
        let drugInsert = DrugInsertStore.shared.queryDrugInsert(lookupCorpus)
        let protocols = DrugInsertStore.shared.queryClinicalProtocols(lookupCorpus)
        var parts: [String] = []
        if let drugInsert {
            parts.append(
                "## Bula em cache (VERBATIM — rótulo aprovado, EUA)\n"
                + "Fármaco: \(drugInsert.portugueseName) (\(drugInsert.genericName))\n"
                + "Citação: \(drugInsert.citation)\n\n"
                + drugInsert.text)
        }
        if !protocols.isEmpty {
            parts.append(
                "## Protocolo brasileiro em cache (VERBATIM — PCDT, Ministério da Saúde)\n"
                + protocols.map { "Citação: \($0.citation)\n\n\($0.text)" }.joined(separator: "\n\n---\n\n"))
        }
        // Inject live physiological, geomagnetic, and rolling summary context into the local turn
        var nowParts: [String] = []
        if let physio = physioSummary {
            var p: [String] = ["Prontidão \(physio.readiness.rawValue)"]
            if let hrv = physio.hrvMs { p.append(String(format: "HRV %.0f ms", hrv)) }
            if let sleep = physio.sleepHours { p.append(String(format: "Sono %.1fh", sleep)) }
            nowParts.append("Fisioma: " + p.joined(separator: " · "))
        }
        if let sky = currentSky {
            var s: [String] = ["Céu \(sky.band.rawValue)", String(format: "Kp %.1f", sky.kp)]
            if let dst = sky.dst { s.append(String(format: "Dst %.0f nT", dst)) }
            nowParts.append(s.joined(separator: " · "))
        }
        if let summary = currentRollingSummary(), !summary.isEmpty {
            nowParts.append("Resumo anterior desta conversa: \(String(summary.suffix(600)))")
        }
        if !nowParts.isEmpty {
            parts.append("[Agora: " + nowParts.joined(separator: " | ") + "]")
        }
        if let visionDigest, !visionDigest.isEmpty {
            parts.append("## Imagem anexada neste turno (leitura Apple Vision no aparelho)\n" + visionDigest)
        }
        if let documentBlock, !documentBlock.isEmpty {
            parts.append(documentBlock)
        }
        if let webBlock, !webBlock.isEmpty {
            parts.append(webBlock)
        }
        parts.append(text)
        return parts.joined(separator: "\n\n")
    }

    func contextualizedUserText(_ text: String) -> String {
        guard let activeSystemInstruction else { return text }
        return activeSystemInstruction
            .split(separator: "\n")
            .map { "[\($0)]" }
            .joined(separator: "\n") + "\n" + text
    }
}
