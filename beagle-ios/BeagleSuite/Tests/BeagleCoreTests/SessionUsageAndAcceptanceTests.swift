import Foundation
import Testing
@testable import BeagleCore

/// Capability declaration (`acceptedCapability`), turn usage, cost chip formatting, and composer visibility rules.
@Suite
@MainActor
struct SessionUsageAndAcceptanceTests {

    private func loomObj(_ extra: String = "") -> [String: Any] {
        let json = """
        {"sid":"claude-1","title":"claude-1","kind":"agent_message","confidence":"exact",
         "detail":"x","observedAt":0,"turns":0\(extra)}
        """
        let data = json.data(using: .utf8)!
        return try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    }

    @Test func acceptedCapabilityComesFromJSONRatherThanSid() throws {
        let obj = loomObj(#","aceita":"somente_leitura""#)
        let snap = try #require(LaneSnapshot(loom: obj))
        #expect(snap.acceptedCapability == .readOnly)
        #expect(snap.family == .claude, "a família segue sendo claude — e não decide capacidade")
    }

    @Test func missingAcceptedCapabilityIsNil() throws {
        let obj = loomObj()
        let snap = try #require(LaneSnapshot(loom: obj))
        #expect(snap.acceptedCapability == nil, "lane sem capacidade declarada não pode virar um chute")
    }

    @Test func redirectAndEnqueueCapabilitiesDecode() throws {
        let redirect = try #require(LaneSnapshot(loom: loomObj(#","aceita":"redireciona""#)))
        #expect(redirect.acceptedCapability == .redirect)
        let enqueue = try #require(LaneSnapshot(loom: loomObj(#","aceita":"enfileira""#)))
        #expect(enqueue.acceptedCapability == .enqueue)
    }

    @Test func statePatchWithoutCapabilityPreservesExistingCapability() {
        let c = FleetStateStore(endpoint: FleetEndpoint(host: "h", scheme: "ws", token: "t"))
        c.handle("""
        {"t":"sessions","sessions":[
          {"sid":"claude-1","title":"claude-1","state":"waiting","detail":"aprovar?",
           "confidence":"exact","observedAt":1000,"aceita":"somente_leitura"}
        ]}
        """)
        #expect(c.lanes.first { $0.sid == "claude-1" }?.acceptedCapability == .readOnly)

        c.handle(#"{"t":"state","sid":"claude-1","state":"running","detail":"trabalhando"}"#)
        let lane = c.lanes.first { $0.sid == "claude-1" }
        #expect(lane?.state == .running, "o patch precisa ter sido aplicado de fato")
        #expect(lane?.acceptedCapability == .readOnly, "silêncio sobre aceita não é revogação da capacidade")
    }

    @Test func statePatchWithUnrecognizedCapabilityResetsToNil() {
        let c = FleetStateStore(endpoint: FleetEndpoint(host: "h", scheme: "ws", token: "t"))
        c.handle("""
        {"t":"sessions","sessions":[
          {"sid":"claude-1","title":"claude-1","state":"waiting","detail":"aprovar?",
           "confidence":"exact","observedAt":1000,"aceita":"redireciona"}
        ]}
        """)
        #expect(c.lanes.first { $0.sid == "claude-1" }?.acceptedCapability == .redirect)

        c.handle(#"{"t":"state","sid":"claude-1","state":"running","detail":"trabalhando","aceita":"colaborativo"}"#)
        let lane = c.lanes.first { $0.sid == "claude-1" }
        #expect(lane?.state == .running, "o patch precisa ter sido aplicado de fato")
        #expect(lane?.acceptedCapability == nil, "valor ilegível tem de zerar — não sei ler não é o mesmo que não mudou")
    }

    @Test func statePatchWithValidCapabilityReplacesPreviousValue() {
        let c = FleetStateStore(endpoint: FleetEndpoint(host: "h", scheme: "ws", token: "t"))
        c.handle("""
        {"t":"sessions","sessions":[
          {"sid":"claude-1","title":"claude-1","state":"waiting","detail":"aprovar?",
           "confidence":"exact","observedAt":1000,"aceita":"redireciona"}
        ]}
        """)
        c.handle(#"{"t":"state","sid":"claude-1","state":"waiting","aceita":"somente_leitura"}"#)
        #expect(c.lanes.first { $0.sid == "claude-1" }?.acceptedCapability == .readOnly,
                "valor válido novo tem de substituir o antigo")
    }

    // MARK: - Turn usage (cost and context)

    @Test func turnUsageUsesLastPositiveCostRatherThanSum() throws {
        let t0 = Date()
        let steps: [SessionStep] = [
            .prompt(id: 1, text: "faz", at: t0),
            .usage(id: 2, contextUsed: 31_578, contextLimit: 1_000_000, usd: 0, at: t0),
            .usage(id: 3, contextUsed: 36_874, contextLimit: 1_000_000, usd: 0, at: t0),
            .usage(id: 4, contextUsed: 38_718, contextLimit: 1_000_000, usd: 0.3728, at: t0),
        ]
        let turn = SessionTurn.group(steps)[0]
        let usage = try #require(turn.usage)
        #expect(abs(usage.usd - 0.3728) <= 0.0001, "o último com custo, não a soma")
        #expect(usage.contextUsed == 38_718, "contexto é absoluto e monotônico: o último vale")
        #expect(usage.contextLimit == 1_000_000)
    }

    @Test func contextLimitComesFromEventRatherThanConstant() {
        let t0 = Date()
        let steps: [SessionStep] = [
            .prompt(id: 1, text: "x", at: t0),
            .usage(id: 2, contextUsed: 28_795, contextLimit: 258_400, usd: 0.01, at: t0),
        ]
        #expect(SessionTurn.group(steps)[0].usage?.contextLimit == 258_400)
    }

    @Test func turnWithoutUsageReturnsNil() {
        let t0 = Date()
        let steps: [SessionStep] = [.prompt(id: 1, text: "x", at: t0),
                                    .message(id: 2, text: "y", at: t0)]
        #expect(SessionTurn.group(steps)[0].usage == nil, "sem evento de uso, o rodapé não mostra custo")
    }

    @Test func usageEventParsesDetail() throws {
        let e = LoomTurnEvent(seq: 9, tsMs: 0, lane: "claude-4", kind: "usage",
                              text: nil, detail: "contexto 38718/1000000 · USD 0.3728", diff: nil,
                              tool: nil, approvalKind: nil)
        let step = try #require(SessionStore.step(from: e))
        guard case .usage(_, let used, let limit, let usd, _) = step else {
            Issue.record("usage tem de virar .usage, não sumir no default")
            return
        }
        #expect(used == 38_718)
        #expect(limit == 1_000_000)
        #expect(abs(usd - 0.3728) <= 0.0001)
    }

    @Test func trailingZeroCostUsageEventDoesNotErasePreviousCost() throws {
        let t0 = Date()
        let steps: [SessionStep] = [
            .prompt(id: 1, text: "x", at: t0),
            .usage(id: 2, contextUsed: 38_000, contextLimit: 1_000_000, usd: 0.3728, at: t0),
            .usage(id: 3, contextUsed: 38_718, contextLimit: 1_000_000, usd: 0, at: t0),
        ]
        let usage = try #require(SessionTurn.group(steps)[0].usage)
        #expect(abs(usage.usd - 0.3728) <= 0.0001, "o zero de fechamento não apaga o custo")
        #expect(usage.contextUsed == 38_718, "mas o contexto é o último, sempre")
    }

    @Test func usageStepIsNotRenderableYetRemainsAccessibleViaTurnUsage() throws {
        let t0 = Date()
        let steps: [SessionStep] = [
            .prompt(id: 1, text: "faz", at: t0),
            .message(id: 2, text: "feito", at: t0),
            .usage(id: 3, contextUsed: 38_718, contextLimit: 1_000_000, usd: 0.3728, at: t0),
        ]
        let turn = SessionTurn.group(steps)[0]
        #expect(turn.steps.count == 3, "os três passos existem no turno")
        #expect(turn.steps.filter(\.isRenderable).count == 2,
                "custo não é fala: não entra na trilha desenhada")
        let usage = try #require(turn.usage)
        #expect(abs(usage.usd - 0.3728) <= 0.0001, "mas o custo continua alcançável pelo rodapé")
    }

    // MARK: - Composer button and placeholder

    @Test func guidanceActionLabelMatchesCapability() {
        #expect(SessionStore.guidanceActionLabel(.redirect) == "GUIAR")
        #expect(SessionStore.guidanceActionLabel(.enqueue) == "ENFILEIRAR")
        #expect(SessionStore.guidanceActionLabel(.readOnly) == nil, "lane de leitura não oferece gesto")
        #expect(SessionStore.guidanceActionLabel(nil) == nil, "sem capacidade declarada, não se oferece nada")
    }

    @Test func composerPlaceholderMatchesCapability() {
        #expect(SessionStore.composerPlaceholder(.readOnly) == nil)
        #expect(SessionStore.composerPlaceholder(.enqueue) == "enfileirar para depois deste…")
        #expect(SessionStore.composerPlaceholder(.redirect) == "guiar o turno em curso…")
    }

    @Test func missingComposerReasonDistinguishesUnknownFromReadOnly() {
        #expect(SessionStore.missingComposerReason(.readOnly) == .readOnlyObserved,
                "o servidor declarou leitura — a tela pode afirmar isso")
        #expect(SessionStore.missingComposerReason(nil) == .capabilityUnknown,
                "silêncio não é declaração de leitura")
        #expect(SessionStore.missingComposerReason(.redirect) == nil, "há caixa; não se aplica")
        #expect(SessionStore.missingComposerReason(.enqueue) == nil, "há caixa; não se aplica")
    }

    // MARK: - Turn footer

    @Test func turnFooterWithPositiveCostShowsFormattedUSD() throws {
        let usage = TurnUsage(contextUsed: 38_718, contextLimit: 1_000_000, usd: 0.3728)
        let text = try #require(SessionStore.turnFooter(duration: 12, usage: usage))
        #expect(text.contains("US$"), "custo > 0 tem de aparecer")
        #expect(text.contains("0,3728"), "\(text)")
        #expect(!text.contains("0.3728"), "app em pt-BR: ponto decimal é o defeito")
    }

    @Test func turnFooterWithZeroCostOmitsUSD() throws {
        let usage = TurnUsage(contextUsed: 38_718, contextLimit: 1_000_000, usd: 0)
        let text = try #require(SessionStore.turnFooter(duration: 12, usage: usage))
        #expect(!text.contains("US$"),
                "custo zero é ruído que treina o olho a ignorar a linha inteira")
    }

    @Test func turnFooterWithoutUsageShowsOnlyDuration() throws {
        let text = try #require(SessionStore.turnFooter(duration: 12, usage: nil))
        #expect(!text.contains("contexto"))
        #expect(!text.contains("US$"))
    }

    @Test func turnFooterWithoutDurationButWithUsageShowsContextAndUSD() throws {
        let usage = TurnUsage(contextUsed: 38_718, contextLimit: 1_000_000, usd: 0.3728)
        let text = try #require(
            SessionStore.turnFooter(duration: nil, usage: usage),
            "sem duração mas com uso, o rodapé não pode sumir"
        )
        #expect(text.contains("contexto"), "\(text)")
        #expect(text.contains("US$"), "\(text)")
        #expect(!(text.contains("s ·") || text.hasPrefix("0s")),
                "sem duração, a linha não pode fingir uma: \(text)")
    }

    @Test func turnFooterWithoutDurationOrUsageIsNil() {
        #expect(SessionStore.turnFooter(duration: nil, usage: nil) == nil)
    }

    @Test func turnFooterUsesEventContextLimitRatherThanConstant() throws {
        let claude = TurnUsage(contextUsed: 20_000, contextLimit: 1_000_000, usd: 0.01)
        let codex = TurnUsage(contextUsed: 20_000, contextLimit: 258_400, usd: 0.01)
        let claudeText = try #require(SessionStore.turnFooter(duration: 5, usage: claude))
        let codexText = try #require(SessionStore.turnFooter(duration: 5, usage: codex))
        #expect(claudeText.contains("contexto 2%"), "\(claudeText)")
        #expect(codexText.contains("contexto 8%"), "\(codexText)")
        #expect(claudeText != codexText, "tetos diferentes têm de render porcentagens diferentes")
    }

    @Test func turnFooterRoundsContextPercentageInsteadOfTruncating() throws {
        let usage = TurnUsage(contextUsed: 6_000, contextLimit: 1_000_000, usd: 0.01)
        let text = try #require(SessionStore.turnFooter(duration: 5, usage: usage))
        #expect(text.contains("contexto 1%"), "\(text)")
    }

    @Test func turnFooterSubOnePercentContextShowsThresholdInsteadOfZero() throws {
        let usage = TurnUsage(contextUsed: 2_000, contextLimit: 1_000_000, usd: 0.01)
        let text = try #require(SessionStore.turnFooter(duration: 5, usage: usage))
        #expect(text.contains("contexto < 1%"), "\(text)")
        #expect(!text.contains("contexto 0%"), "\(text)")
    }

    @Test func turnFooterExactZeroContextShowsZeroWithoutThreshold() throws {
        let usage = TurnUsage(contextUsed: 0, contextLimit: 1_000_000, usd: 0)
        let text = try #require(SessionStore.turnFooter(duration: 5, usage: usage))
        #expect(text.contains("contexto 0%"), "\(text)")
        #expect(!text.contains("< 1%"), "\(text)")
    }

    @Test func turnFooterContextAtOrAboveOnePercentShowsNormalPercentage() throws {
        let usage = TurnUsage(contextUsed: 20_000, contextLimit: 1_000_000, usd: 0.01)
        let text = try #require(SessionStore.turnFooter(duration: 5, usage: usage))
        #expect(text.contains("contexto 2%"), "\(text)")
        #expect(!text.contains("< 1%"), "\(text)")
    }

    // MARK: - Single approval prompt per turn

    @Test func standaloneDiffAndApprovalCardOfferSingleResponseSurface() {
        let t0 = Date()
        let steps: [SessionStep] = [
            .prompt(id: 1, text: "muda o arquivo", at: t0),
            .message(id: 2, text: "vou propor um patch", at: t0),
            .diff(id: 3, patch: "--- a\n+++ b\n-x\n+y", at: t0),
            .approval(id: 4, kind: .patch, detail: "aplicar?", at: t0),
        ]
        #expect(SessionStore.approvalPromptCount(steps) == 1,
                "diff avulso e card no mesmo turno — só o card responde")
    }

    @Test func zeroResponseSurfacesWithoutPendingApproval() {
        let t0 = Date()
        let steps: [SessionStep] = [.prompt(id: 1, text: "muda", at: t0),
                                    .diff(id: 2, patch: "--- a\n+++ b", at: t0)]
        #expect(SessionStore.approvalPromptCount(steps) == 0,
                "diff sem pedido pendente é só leitura — nada responde")
    }

    @Test func acpApprovalWithEmbeddedDiffOffersSingleResponseSurface() {
        let t0 = Date()
        let steps: [SessionStep] = [
            .prompt(id: 1, text: "aplica no ACP", at: t0),
            .approval(id: 2, kind: .patch, detail: "aplicar?",
                      diff: "--- a\n+++ b\n-x\n+y", at: t0),
        ]
        #expect(SessionStore.approvalPromptCount(steps) == 1)
    }

    // MARK: - Fleet cost chip

    @Test func zeroCostChipValueIsNil() {
        #expect(SessionStore.costChipValue(0) == nil, "zero é ruído — o servidor já omite a chave")
    }

    @Test func positiveCostChipValueFormatsPtBRCurrency() throws {
        let text = try #require(SessionStore.costChipValue(0.42))
        #expect(text.contains("0,42"), "\(text)")
        #expect(!text.contains("0.42"), "\(text)")
    }

    @Test func costChipAboveOneCentUsesTwoDecimals() throws {
        let text = try #require(SessionStore.costChipValue(12.3456))
        #expect(text.contains("12,35"), "\(text)")
        #expect(!text.contains("12.35"), "\(text)")
    }

    @Test func subCentCostChipDoesNotRoundToZero() throws {
        let text = try #require(SessionStore.costChipValue(0.0042))
        #expect(!(text.contains("0.00") || text.contains("0,00")),
                "abaixo de um centavo não pode afirmar zero: \(text)")
        #expect(text.contains(","), "\(text)")
        #expect(text == "< US$ 0,01", "\(text)")
    }

    @Test func oneCentThresholdDerivesFromSameCurrencyFormatter() throws {
        let oneCent = try #require(SessionStore.costChipValue(0.01))
        #expect(SessionStore.costChipValue(0.0042) == "< " + oneCent,
                "o limiar tem de sair do mesmo formatador, não de um literal")
    }

    @Test func costChipGroupsThousandsInBrazilianFormat() {
        #expect(SessionStore.costChipValue(1234.5678) == "US$ 1.234,57")
    }

    @Test func allCurrencyStringsUseCommaAsDecimalSeparator() throws {
        var produced: [String] = []
        for usd in [0.0042, 0.01, 0.42, 12.3456, 1234.5678, 987654.321] {
            produced.append(try #require(SessionStore.costChipValue(usd)))
            produced.append(SessionStore.accessibilityCostSuffix(usd))
            let usage = TurnUsage(contextUsed: 38_718, contextLimit: 1_000_000, usd: usd)
            produced.append(try #require(SessionStore.turnFooter(duration: 12, usage: usage)))
        }
        for s in produced {
            #expect(s.contains("US$"), "amostra sem dinheiro, o teste não provaria nada: \(s)")
            #expect(decimalSeparator(of: s) == ",",
                    "separador decimal errado numa string de dinheiro: \(s)")
        }
    }

    private func decimalSeparator(of s: String) -> Character? {
        s.last { $0 == "," || $0 == "." }
    }

    @Test func usdDecodesFromSessionsJSON() throws {
        let obj = loomObj(#","usd":0.42"#)
        let snap = try #require(LaneSnapshot(loom: obj))
        #expect(abs(snap.usd - 0.42) <= 0.0001)
    }

    @Test func missingUsdDefaultsToZero() throws {
        let obj = loomObj()
        let snap = try #require(LaneSnapshot(loom: obj))
        #expect(abs(snap.usd - 0) <= 0.0001)
    }

    @Test func statePatchWithoutUsdPreservesCost() {
        let c = FleetStateStore(endpoint: FleetEndpoint(host: "h", scheme: "ws", token: "t"))
        c.handle("""
        {"t":"sessions","sessions":[
          {"sid":"claude-1","title":"claude-1","state":"waiting","detail":"aprovar?",
           "confidence":"exact","observedAt":1000,"usd":0.42}
        ]}
        """)
        #expect(abs((c.lanes.first { $0.sid == "claude-1" }?.usd ?? -1) - 0.42) <= 0.0001)

        c.handle(#"{"t":"state","sid":"claude-1","state":"running","detail":"trabalhando"}"#)
        let lane = c.lanes.first { $0.sid == "claude-1" }
        #expect(lane?.state == .running, "o patch precisa ter sido aplicado de fato")
        #expect(abs((lane?.usd ?? -1) - 0.42) <= 0.0001,
                "silêncio sobre usd não é o custo virando zero")
    }

    // MARK: - Accessibility cost suffix

    @Test func accessibilityCostSuffixIsEmptyWhenZero() {
        #expect(SessionStore.accessibilityCostSuffix(0) == "",
                "custo zero não deve aparecer nem na fala nem no texto")
    }

    @Test func accessibilityCostSuffixContainsFormattedValueWhenPositive() {
        let suffix = SessionStore.accessibilityCostSuffix(0.42)
        #expect(!suffix.isEmpty, "custo positivo tem de anunciar algo")
        #expect(suffix.contains("0,42"), "\(suffix)")
        #expect(!suffix.contains("0.42"), "\(suffix)")
    }

    @Test func accessibilityCostSuffixBelowOneCentDoesNotRoundToZero() {
        let suffix = SessionStore.accessibilityCostSuffix(0.0042)
        #expect(!(suffix.contains("0.00") || suffix.contains("0,00")), "\(suffix)")
        #expect(!suffix.isEmpty)
    }

    // MARK: - Cost chip staleness inheritance

    private func laneWithCost(_ usd: Double, observedSecondsAgo seconds: TimeInterval) -> LaneSnapshot {
        LaneSnapshot(sid: "claude-1", title: "claude-1", state: .running,
                     observedAt: Date().addingTimeInterval(-seconds),
                     confidence: .exact, usd: usd)
    }

    @Test func freshCostChipOmitsStaleBadge() throws {
        let chip = try #require(SessionStore.costChip(laneWithCost(12.3456, observedSecondsAgo: 5)))
        #expect(!chip.isStale, "5s atrás está dentro da tolerância de frescor da lane")
        #expect(chip.displayText == chip.value, "sem marca, o chip é só o valor")
        #expect(!chip.displayText.contains(SessionStore.staleCostBadgeSuffix), "\(chip.displayText)")
        #expect(chip.displayText.contains("12,35"), "\(chip.displayText)")
    }

    @Test func staleCostChipCarriesBadgeWhileKeepingValueReadable() throws {
        let chip = try #require(SessionStore.costChip(laneWithCost(12.3456, observedSecondsAgo: 600)))
        #expect(chip.isStale, "10 minutos sem observação não é um número atual")
        #expect(chip.displayText.contains(SessionStore.staleCostBadgeSuffix),
                "dado velho tem de PARECER velho, e a marca precisa ser texto: \(chip.displayText)")
        #expect(chip.displayText.contains("12,35"),
                "o valor tem de continuar legível ao lado da marca: \(chip.displayText)")
        #expect(chip.value == "US$ 12,35", "o valor sozinho não muda por estar velho")
        #expect(chip.displayText.hasPrefix(chip.value),
                "o número vem primeiro; a marca é sufixo: \(chip.displayText)")
    }

    @Test func neverObservedLaneCostChipIsStale() throws {
        let lane = LaneSnapshot(sid: "claude-1", title: "claude-1", state: .running,
                                observedAt: nil, usd: 0.42)
        let chip = try #require(SessionStore.costChip(lane))
        #expect(chip.isStale, "sem observação nenhuma, nada garante que o custo seja atual")
        #expect(chip.displayText.contains("0,42"), "\(chip.displayText)")
    }

    @Test func zeroCostChipRemainsNilRegardlessOfStaleness() {
        #expect(SessionStore.costChip(laneWithCost(0, observedSecondsAgo: 5)) == nil,
                "custo zero fresco: nada a desenhar")
        #expect(SessionStore.costChip(laneWithCost(0, observedSecondsAgo: 600)) == nil,
                "custo zero velho segue sem chip — velho não inventa gasto")
    }

    @Test func staleAccessibilityCostSuffixAnnouncesValueAndAge() {
        let stale = SessionStore.accessibilityCostSuffix(laneWithCost(12.3456, observedSecondsAgo: 600))
        #expect(stale.contains("12,35"), "o valor tem de ser falado: \(stale)")
        #expect(stale.contains("antiga"),
                "a idade da leitura tem de ser falada junto do valor: \(stale)")

        let fresh = SessionStore.accessibilityCostSuffix(laneWithCost(12.3456, observedSecondsAgo: 5))
        #expect(fresh.contains("12,35"), "\(fresh)")
        #expect(!fresh.contains("antiga"),
                "custo fresco não pode ser anunciado como antigo: \(fresh)")
    }

    @Test func accessibilityAndVisualCostChipAgreeOnStaleness() throws {
        for seconds in [5.0, 600.0] {
            let lane = laneWithCost(0.42, observedSecondsAgo: seconds)
            let chip = try #require(SessionStore.costChip(lane))
            #expect(SessionStore.accessibilityCostSuffix(lane) ==
                    SessionStore.accessibilityCostSuffix(lane.usd, isStale: chip.isStale),
                    "a fala tem de sair da mesma decisão que o desenho")
        }
    }

    // MARK: - Unknown capability cause when link is down

    @Test func nilOrLiveLinkProducesTransientUnknownCapabilityCause() {
        #expect(SessionStore.unknownCapabilityCause(link: nil) == .transient,
                "sem link nenhum ainda (ex.: retrato/fixture), o texto de sempre está certo")
        #expect(SessionStore.unknownCapabilityCause(link: .idle) == .transient,
                "arranque, antes de qualquer queda")
        #expect(SessionStore.unknownCapabilityCause(link: .connecting) == .transient)
        #expect(SessionStore.unknownCapabilityCause(link: .live) == .transient,
                "link de pé: se aceita é nil, é o quadro DESTA lane que não chegou")
    }

    @Test func downLinkReusesFleetLinkDescriptionForUnknownCapabilityCause() {
        #expect(SessionStore.unknownCapabilityCause(link: .failed("boom")) ==
                .linkDown(FleetStateStore.linkDescription(.failed("boom"))))
        #expect(SessionStore.unknownCapabilityCause(link: .reconnecting) ==
                .linkDown(FleetStateStore.linkDescription(.reconnecting)))

        guard case .linkDown(let reason) = SessionStore.unknownCapabilityCause(
            link: .retrying(reason: "connection refused", attempts: 13)
        ) else {
            Issue.record(".retrying tem de virar .linkDown, nunca .transient")
            return
        }
        #expect(reason.contains("connection refused"), "\(reason)")
        #expect(reason.contains("13"), "\(reason)")
        #expect(!reason.localizedCaseInsensitiveContains("desisti"), "\(reason)")
    }
}
