//
//  PhysioStore+StateOfMind.swift
//  BeagleCore
//

import Foundation
#if canImport(HealthKit)
import HealthKit

@MainActor
extension PhysioStore {
    /// Latest State of Mind (last 6 h, with labels, kind and date) + latest heart-rate sample.
    /// Best-effort: any failure yields the fields that did load, never a fabricated value.
    func queryAfetoDoMomento() async -> AfetoDoMomento {
        var afeto = AfetoDoMomento()
        if let hr = try? await latestQuantitySample(
            identifier: .heartRate,
            unit: HKUnit.count().unitDivided(by: .minute()),
            lookbackDays: 1
        ) {
            afeto.batimentoBpm = hr.value
            afeto.batimentoEm = hr.date
        }
        guard #available(iOS 18.0, watchOS 11.0, macOS 15.0, *) else { return afeto }
        let end = Date()
        let predicate = HKQuery.predicateForSamples(
            withStart: end.addingTimeInterval(-AfetoAoVivo.janelaAfeto), end: end
        )
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        let sample: HKStateOfMind? = try? await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKSampleType.stateOfMindType(), predicate: predicate, limit: 1, sortDescriptors: [sort]
            ) { _, samples, error in
                if let error { continuation.resume(throwing: error); return }
                continuation.resume(returning: samples?.first as? HKStateOfMind)
            }
            healthStore.execute(query)
        }
        if let sample {
            afeto.valence = sample.valence
            afeto.rotulos = sample.labels.compactMap(Self.chaveDoRotulo)
            afeto.humorDoDia = sample.kind == .dailyMood
            afeto.registradoEm = sample.endDate
        }
        return afeto
    }

    /// Stable key for each HKStateOfMind.Label (imported ObjC enum: String(describing:) is not
    /// guaranteed to be the case name). Keys match AfetoAoVivo.rotulosPT.
    @available(iOS 18.0, watchOS 11.0, macOS 15.0, *)
    private static func chaveDoRotulo(_ label: HKStateOfMind.Label) -> String? {
        switch label {
        case .amazed: "amazed"
        case .amused: "amused"
        case .angry: "angry"
        case .anxious: "anxious"
        case .ashamed: "ashamed"
        case .brave: "brave"
        case .calm: "calm"
        case .content: "content"
        case .disappointed: "disappointed"
        case .discouraged: "discouraged"
        case .disgusted: "disgusted"
        case .embarrassed: "embarrassed"
        case .excited: "excited"
        case .frustrated: "frustrated"
        case .grateful: "grateful"
        case .guilty: "guilty"
        case .happy: "happy"
        case .hopeless: "hopeless"
        case .irritated: "irritated"
        case .jealous: "jealous"
        case .joyful: "joyful"
        case .lonely: "lonely"
        case .passionate: "passionate"
        case .peaceful: "peaceful"
        case .proud: "proud"
        case .relieved: "relieved"
        case .sad: "sad"
        case .scared: "scared"
        case .stressed: "stressed"
        case .surprised: "surprised"
        case .worried: "worried"
        case .annoyed: "annoyed"
        case .confident: "confident"
        case .drained: "drained"
        case .hopeful: "hopeful"
        case .indifferent: "indifferent"
        case .overwhelmed: "overwhelmed"
        case .satisfied: "satisfied"
        @unknown default: nil
        }
    }

    /// Query the latest State of Mind valence from HealthKit (iOS 18+).
    /// Returns a value from -1.0 (very unpleasant) to 1.0 (very pleasant), or nil.
    func queryStateOfMind() async -> Double? {
        guard #available(iOS 18.0, watchOS 11.0, macOS 15.0, *) else { return nil }
        let sampleType = HKSampleType.stateOfMindType()
        let end = Date()
        let start = Calendar.current.date(byAdding: .day, value: -3, to: end) ?? end.addingTimeInterval(-86400 * 3)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)

        return try? await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Double?, Error>) in
            let query = HKSampleQuery(sampleType: sampleType, predicate: predicate, limit: 1, sortDescriptors: [sort]) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let sample = samples?.first as? HKStateOfMind else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: sample.valence)
            }
            healthStore.execute(query)
        }
    }
}
#endif
