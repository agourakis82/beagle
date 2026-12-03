//
//  PresenceState.swift
//  BeagleCore — companion presence state, breathing rhythm, and pure state resolver.
//

import Foundation

// MARK: - Presence State

/// Presence loop states. Explicit Portuguese `rawValue`s are preserved so bundle video/poster
/// assets (`st-atento.mp4`, `lp-acolhendo.mp4`, etc.) resolve unchanged.
public enum PresenceState: String, Sendable, Equatable, CaseIterable {
    /// Backgrounded or long idle.
    case asleep = "adormecido"
    /// Awake resting state while reading the conversation.
    case attentive = "atento"
    /// User is actively speaking or composing.
    case listening = "ouvindo"
    /// Companion is generating a response.
    case thinking = "pensando"

    // MARK: Ceremony / Transition — play once and return to base
    case awakening = "despertar"
    case recognizing = "reconhecendo"
    case fallingAsleep = "adormecendo"

    // MARK: Emotional register (reactive strictly to explicit user words, never inferred mood)
    case welcoming = "acolhendo"
    case celebrating = "celebrando"
    case concerned = "preocupado"
    case silent = "silencio"
    case firm = "firme"

    // MARK: Internal cognitive work
    case searching = "buscando"
    case synthesizing = "sintetizando"
    case extendedListening = "escutando-longo"

    // MARK: Measured sky & circadian world context
    case storm = "tempestade"
    case lateNight = "madrugada"
    case morning = "manha"

    // MARK: Compact gaze strip
    case gaze = "olhar"

    public enum Group: Sendable {
        case base, ceremony, emotion, cognitive, world, special
    }

    public var group: Group {
        switch self {
        case .asleep, .attentive, .listening, .thinking: return .base
        case .awakening, .recognizing, .fallingAsleep: return .ceremony
        case .welcoming, .celebrating, .concerned, .silent, .firm: return .emotion
        case .searching, .synthesizing, .extendedListening: return .cognitive
        case .storm, .lateNight, .morning: return .world
        case .gaze: return .special
        }
    }

    /// Ceremony transitions play once and return to a base loop; all others loop continuously.
    public var playsOnce: Bool { group == .ceremony }

    /// Bundle resource stem (`st-atento` / `lp-acolhendo`).
    public var loopResource: String {
        group == .base ? "st-\(rawValue)" : "lp-\(rawValue)"
    }

    /// Guaranteed embedded base state fallback when an optional loop asset is absent.
    public var fallbackBase: PresenceState {
        switch group {
        case .base: return self
        case .ceremony: return .attentive
        case .emotion: return .attentive
        case .cognitive: return .thinking
        case .world: return .attentive
        case .special: return .attentive
        }
    }
}

// MARK: - Breathing Rhythm

/// Breathing cadence driving companion presence animations.
/// `.measured` requires both BPM and `observedAt`; `.neutral` represents absence of fresh data.
public enum PresenceBreath: Sendable, Equatable {
    case measured(bpm: Double, at: Date)
    case neutral

    public static let neutralPeriod: Double = 6.0
    public static let defaultMaxAge: TimeInterval = 30 * 60

    public var isMeasured: Bool {
        if case .measured = self { return true }
        return false
    }

    public var bpm: Double? {
        if case let .measured(bpm, _) = self { return bpm }
        return nil
    }

    public var observedAt: Date? {
        if case let .measured(_, at) = self { return at }
        return nil
    }

    /// Cycle period in seconds, clamped to 4–20 BPM when measured.
    public var period: Double {
        switch self {
        case let .measured(bpm, _):
            return 60.0 / max(4.0, min(20.0, bpm))
        case .neutral:
            return Self.neutralPeriod
        }
    }

    /// Amplitude multiplier — `.neutral` breathes visibly shallower so unmeasured data never
    /// masquerades as observed physiology.
    public var amplitude: Double {
        switch self {
        case .measured: return 1.0
        case .neutral:  return 0.45
        }
    }

    public static func from(bpm: Double?, observedAt: Date?) -> PresenceBreath {
        guard let bpm, let observedAt, bpm >= 4 else { return .neutral }
        return .measured(bpm: bpm, at: observedAt)
    }

    public func resolved(now: Date, maxAge: TimeInterval = PresenceBreath.defaultMaxAge) -> PresenceBreath {
        guard case let .measured(_, at) = self else { return .neutral }
        return now.timeIntervalSince(at) <= maxAge ? self : .neutral
    }
}

// MARK: - Presence Resolver

/// Pure `Sendable` resolver mapping UI/session signals + `now` into a `PresenceState`.
public struct PresenceResolver: Sendable, Equatable {
    public var isStreaming: Bool
    public var isVoiceListening: Bool
    public var composerFocused: Bool
    public var isActive: Bool
    public var lastInteraction: Date?
    public var idleThreshold: TimeInterval
    public var isSearchingMemory: Bool
    public var isSynthesizing: Bool
    public var isExtendedVoice: Bool
    public var lastUserUtterance: String?
    public var hour: Int?
    public var sky: SkyBand?

    public init(isStreaming: Bool = false,
                isVoiceListening: Bool = false,
                composerFocused: Bool = false,
                isActive: Bool = true,
                lastInteraction: Date? = nil,
                idleThreshold: TimeInterval = 150,
                isSearchingMemory: Bool = false,
                isSynthesizing: Bool = false,
                isExtendedVoice: Bool = false,
                lastUserUtterance: String? = nil,
                hour: Int? = nil,
                sky: SkyBand? = nil) {
        self.isStreaming = isStreaming
        self.isVoiceListening = isVoiceListening
        self.composerFocused = composerFocused
        self.isActive = isActive
        self.lastInteraction = lastInteraction
        self.idleThreshold = idleThreshold
        self.isSearchingMemory = isSearchingMemory
        self.isSynthesizing = isSynthesizing
        self.isExtendedVoice = isExtendedVoice
        self.lastUserUtterance = lastUserUtterance
        self.hour = hour
        self.sky = sky
    }

    public func state(now: Date) -> PresenceState {
        if !isActive { return .asleep }
        let isBusy = isStreaming || isVoiceListening || composerFocused
            || isSearchingMemory || isSynthesizing || isExtendedVoice
        if !isBusy, let last = lastInteraction,
           now.timeIntervalSince(last) > idleThreshold { return .asleep }
        return PresenceState.resolve(PresenceInput(
            isAppActive: isActive,
            isComposing: isVoiceListening || composerFocused,
            isGenerating: isStreaming,
            isSearchingMemory: isSearchingMemory,
            isSynthesizing: isSynthesizing,
            isExtendedVoice: isExtendedVoice,
            lastUserUtterance: lastUserUtterance,
            hour: hour,
            sky: sky))
    }
}

// MARK: - Pure Presence Input & Table Rules

public struct PresenceInput: Sendable {
    public var isAppActive: Bool
    public var isComposing: Bool
    public var isGenerating: Bool
    public var isSearchingMemory: Bool
    public var isSynthesizing: Bool
    public var isExtendedVoice: Bool
    public var lastUserUtterance: String?
    public var hour: Int?
    public var sky: SkyBand?

    public init(isAppActive: Bool = true, isComposing: Bool = false, isGenerating: Bool = false,
                isSearchingMemory: Bool = false, isSynthesizing: Bool = false,
                isExtendedVoice: Bool = false, lastUserUtterance: String? = nil,
                hour: Int? = nil, sky: SkyBand? = nil) {
        self.isAppActive = isAppActive
        self.isComposing = isComposing
        self.isGenerating = isGenerating
        self.isSearchingMemory = isSearchingMemory
        self.isSynthesizing = isSynthesizing
        self.isExtendedVoice = isExtendedVoice
        self.lastUserUtterance = lastUserUtterance
        self.hour = hour
        self.sky = sky
    }
}

public extension PresenceState {

    /// Matches explicit emotional cues written by the user (in pt-BR), never inferred from biometrics.
    static func emotion(fromUtterance text: String?) -> PresenceState? {
        guard let t = text?
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR")),
              !t.isEmpty else { return nil }

        let welcomeTriggers = ["morreu", "morrer", "morrendo", "morri", "perdi", "faleceu",
                               "sozinho", "sozinha", "triste", "chorando", "chorar",
                               "nao aguento", "exausto", "exausta", "cansado", "cansada"]
        let celebrateTriggers = ["consegui", "deu certo", "funcionou", "passou", "aprovad", "ganhei",
                                 "consegimos", "conseguimos", "finalmente", "deu bom"]
        let concernTriggers = ["medo", "ansios", "aflito", "aflita", "tenso", "tensa", "urgente",
                               "nao sei o que fazer", "piorou", "grave"]
        let silenceTriggers = ["so queria", "nao sei o que dizer", "fica comigo", "so quero silencio",
                               "nao quero falar"]

        if silenceTriggers.contains(where: t.contains) { return .silent }
        if welcomeTriggers.contains(where: t.contains) { return .welcoming }
        if concernTriggers.contains(where: t.contains) { return .concerned }
        if celebrateTriggers.contains(where: t.contains) { return .celebrating }
        return nil
    }

    /// Priority-ordered pure state resolution.
    static func resolve(_ input: PresenceInput) -> PresenceState {
        if !input.isAppActive { return .asleep }
        if input.isSynthesizing { return .synthesizing }
        if input.isSearchingMemory { return .searching }
        if input.isExtendedVoice { return .extendedListening }
        if input.isGenerating { return emotion(fromUtterance: input.lastUserUtterance) ?? .thinking }
        if input.isComposing { return .listening }
        if input.sky == .storm { return .storm }
        if let h = input.hour {
            if h >= 0 && h < 5 { return .lateNight }
            if h >= 5 && h < 9 { return .morning }
        }
        return .attentive
    }
}
