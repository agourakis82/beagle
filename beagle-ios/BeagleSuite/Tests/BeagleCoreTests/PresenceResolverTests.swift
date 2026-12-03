//
//  PresenceResolverTests.swift
//  BeagleCoreTests — presence resolver table + breathing honesty tests.
//

import Testing
import Foundation
@testable import BeagleCore

@Suite("PresenceResolver")
struct PresenceResolverTests {

    private let now = Date(timeIntervalSinceReferenceDate: 1_000_000)

    @Test("fora de .active adormece, mesmo streaming")
    func inactiveSleeps() {
        let r = PresenceResolver(isStreaming: true, isVoiceListening: true,
                                 composerFocused: true, isActive: false)
        #expect(r.state(now: now) == .asleep)
    }

    @Test("streaming vence entrada do usuário")
    func streamingWins() {
        let r = PresenceResolver(isStreaming: true, isVoiceListening: true, composerFocused: true)
        #expect(r.state(now: now) == .thinking)
    }

    @Test("voz e composer levam a ouvindo")
    func listening() {
        #expect(PresenceResolver(isVoiceListening: true).state(now: now) == .listening)
        #expect(PresenceResolver(composerFocused: true).state(now: now) == .listening)
    }

    @Test("silêncio longo adormece; silêncio curto não")
    func idle() {
        let quiet = PresenceResolver(lastInteraction: now.addingTimeInterval(-600), idleThreshold: 150)
        #expect(quiet.state(now: now) == .asleep)
        let recent = PresenceResolver(lastInteraction: now.addingTimeInterval(-10), idleThreshold: 150)
        #expect(recent.state(now: now) == .attentive)
    }

    @Test("sem interação registrada fica atento, não adormecido")
    func noInteractionYet() {
        #expect(PresenceResolver().state(now: now) == .attentive)
    }

    @Test("tabela completa é determinística")
    func table() {
        let cases: [(PresenceResolver, PresenceState)] = [
            (PresenceResolver(isActive: false), .asleep),
            (PresenceResolver(isStreaming: true), .thinking),
            (PresenceResolver(composerFocused: true), .listening),
            (PresenceResolver(isVoiceListening: true), .listening),
            (PresenceResolver(lastInteraction: now.addingTimeInterval(-1000)), .asleep),
            (PresenceResolver(lastInteraction: now), .attentive),
        ]
        for (r, expected) in cases {
            #expect(r.state(now: now) == expected)
        }
    }

    @Test("todo estado tem um nome de laço distinto")
    func loopNames() {
        let names = Set(PresenceState.allCases.map(\.loopResource))
        #expect(names.count == PresenceState.allCases.count)
        #expect(names.contains("st-atento"))
    }
}

@Suite("PresenceBreath")
struct PresenceBreathTests {

    private let now = Date(timeIntervalSinceReferenceDate: 1_000_000)

    @Test("neutro não expõe bpm nem observedAt")
    func neutralIsHonest() {
        #expect(PresenceBreath.neutral.bpm == nil)
        #expect(PresenceBreath.neutral.observedAt == nil)
        #expect(PresenceBreath.neutral.isMeasured == false)
    }

    @Test("neutro respira mais raso que medido — a diferença é visível")
    func neutralAmplitudeIsSmaller() {
        #expect(PresenceBreath.neutral.amplitude < PresenceBreath.measured(bpm: 12, at: now).amplitude)
    }

    @Test("período segue o bpm e é grampeado")
    func period() {
        #expect(abs(PresenceBreath.measured(bpm: 15, at: now).period - 4.0) < 1e-9)
        #expect(abs(PresenceBreath.measured(bpm: 200, at: now).period - 3.0) < 1e-9)
        #expect(abs(PresenceBreath.measured(bpm: 0.5, at: now).period - 15.0) < 1e-9)
        #expect(PresenceBreath.neutral.period == PresenceBreath.neutralPeriod)
    }

    @Test("from() exige bpm E observedAt")
    func fromRequiresBoth() {
        #expect(PresenceBreath.from(bpm: 12, observedAt: nil) == .neutral)
        #expect(PresenceBreath.from(bpm: nil, observedAt: now) == .neutral)
        #expect(PresenceBreath.from(bpm: nil, observedAt: nil) == .neutral)
        #expect(PresenceBreath.from(bpm: 12, observedAt: now) == .measured(bpm: 12, at: now))
    }

    @Test("medida velha deixa de ser observação")
    func staleness() {
        let fresh = PresenceBreath.measured(bpm: 12, at: now.addingTimeInterval(-60))
        #expect(fresh.resolved(now: now).isMeasured)
        let stale = PresenceBreath.measured(bpm: 12, at: now.addingTimeInterval(-24 * 3600))
        #expect(stale.resolved(now: now) == .neutral)
    }
}

// MARK: - Pure PresenceInput resolution

@Test("app em background dorme, independentemente do resto")
func presenceSleepsInBackground() {
    let input = PresenceInput(isAppActive: false, isGenerating: true, isSearchingMemory: true)
    #expect(PresenceState.resolve(input) == .asleep)
}

@Test("trabalho interno ganha de emoção enquanto acontece")
func cognitiveWorkBeatsEmotion() {
    let input = PresenceInput(isGenerating: true, isSearchingMemory: true, lastUserUtterance: "morreu um paciente meu")
    #expect(PresenceState.resolve(input) == .searching)
}

@Test("emoção vem do que ELE escreveu, e só enquanto o companion responde")
func emotionComesFromUtterance() {
    let responding = PresenceInput(isGenerating: true, lastUserUtterance: "acabou de morrer um paciente meu")
    #expect(PresenceState.resolve(responding) == .welcoming)
    let idle = PresenceInput(isGenerating: false, lastUserUtterance: "acabou de morrer um paciente meu")
    #expect(PresenceState.resolve(idle) == .attentive)
}

@Test("sem palavra no texto, não há emoção inventada")
func noTriggerWordMeansNoEmotion() {
    #expect(PresenceState.emotion(fromUtterance: "qual a dose de enoxaparina?") == nil)
    #expect(PresenceState.emotion(fromUtterance: nil) == nil)
    #expect(PresenceState.emotion(fromUtterance: "") == nil)
}

@Test("céu sem medida NÃO vira tempestade")
func unmeasuredSkyNeverBecomesStorm() {
    #expect(PresenceState.resolve(PresenceInput(hour: 14, sky: nil)) == .attentive)
    #expect(PresenceState.resolve(PresenceInput(hour: 14, sky: .storm)) == .storm)
    #expect(PresenceState.resolve(PresenceInput(hour: 14, sky: .active)) == .attentive)
    #expect(PresenceState.resolve(PresenceInput(hour: 14, sky: .calm)) == .attentive)
}

@Test("madrugada e manhã só quando a hora é conhecida")
func circadianWorldStatesRequireKnownHour() {
    #expect(PresenceState.resolve(PresenceInput(hour: 3)) == .lateNight)
    #expect(PresenceState.resolve(PresenceInput(hour: 7)) == .morning)
    #expect(PresenceState.resolve(PresenceInput(hour: nil)) == .attentive)
}

@Test("todo laço tem base de queda entre os quatro embarcados")
func allFallBackToEmbeddedBase() {
    for state in PresenceState.allCases {
        #expect(state.fallbackBase.group == .base)
    }
}

@Test("o nome do recurso bate com o prefixo do grupo")
func resourcePrefixMatchesGroup() {
    #expect(PresenceState.attentive.loopResource == "st-atento")
    #expect(PresenceState.welcoming.loopResource == "lp-acolhendo")
    #expect(PresenceState.extendedListening.loopResource == "lp-escutando-longo")
}
