//
//  LiveAffect.swift
//  BeagleCore — user-logged State of Mind and live heart rate for `## Agora`.
//

import Foundation
import Synchronization

public struct MomentAffect: Sendable, Equatable {
    /// −1…1, as recorded in HealthKit.
    public var valence: Double?
    /// HKStateOfMind label keys (e.g. "anxious", "calm").
    public var labels: [String]
    /// `true` for daily mood; `false` for momentary emotion.
    public var isDailyMood: Bool
    public var recordedAt: Date?
    public var heartRateBPM: Double?
    public var heartRateRecordedAt: Date?

    public init(valence: Double? = nil, labels: [String] = [], isDailyMood: Bool = false,
                recordedAt: Date? = nil, heartRateBPM: Double? = nil, heartRateRecordedAt: Date? = nil) {
        self.valence = valence
        self.labels = labels
        self.isDailyMood = isDailyMood
        self.recordedAt = recordedAt
        self.heartRateBPM = heartRateBPM
        self.heartRateRecordedAt = heartRateRecordedAt
    }
}

public enum LiveAffect {
    static let affectWindow: TimeInterval = 6 * 60 * 60
    static let heartRateWindow: TimeInterval = 15 * 60

    private static let current = Mutex<MomentAffect?>(nil)

    /// Updated by PhysioStore on each HealthKit read.
    public static func set(_ affect: MomentAffect?) {
        current.withLock { $0 = affect }
    }

    /// Adds only still-fresh fields to the outgoing chat payload.
    static func apply(_ body: inout [String: any Sendable], now: Date = Date()) {
        for (key, value) in fields(current.withLock { $0 }, now: now) {
            body[key] = value
        }
    }

    /// Pure projection: wire fields emitted for a snapshot at `now`.
    ///
    /// Labels are only sent when logged on the same calendar day because the server floor
    /// phrases them as `Vi que você mesmo se registrou "<rótulo>" hoje.`
    nonisolated static func fields(_ affect: MomentAffect?, now: Date,
                                   calendar: Calendar = .current) -> [String: any Sendable] {
        guard let affect else { return [:] }
        var out: [String: any Sendable] = [:]

        if let when = affect.recordedAt, now.timeIntervalSince(when) >= 0,
           now.timeIntervalSince(when) <= affectWindow {
            if let v = affect.valence { out["state_of_mind"] = v }
            if calendar.isDate(when, inSameDayAs: now), let label = spokenLabel(affect) {
                out["state_of_mind_label"] = label
            }
        }

        if let bpm = affect.heartRateBPM, let when = affect.heartRateRecordedAt,
           now.timeIntervalSince(when) >= 0, now.timeIntervalSince(when) <= heartRateWindow,
           bpm > 20, bpm < 250 {
            out["heart_rate"] = bpm
        }
        return out
    }

    /// "ansioso, estressado" — localized pt-BR labels in user order.
    nonisolated static func spokenLabel(_ affect: MomentAffect) -> String? {
        let names = affect.labels.compactMap { portugueseLabels[$0.lowercased()] }
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    /// All 38 HKStateOfMind.Label keys translated to pt-BR.
    nonisolated static let portugueseLabels: [String: String] = [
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
