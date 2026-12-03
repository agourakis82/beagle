//
//  HRVMonitor.swift
//  BeagleWatch
//
//  HealthKit SDNN heart-rate-variability monitor for watchOS flow classification.
//

import Foundation
import HealthKit
import Observation

@Observable
@MainActor
final class HRVMonitor {
    enum FlowState: String { case flow, normal, stress, unknown }

    private let healthStore = HKHealthStore()
    private let hrvType = HKQuantityType.quantityType(forIdentifier: .heartRateVariabilitySDNN)!

    var latestHRV: Double = 0
    var flowState: FlowState = .unknown

    func start() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        do {
            try await healthStore.requestAuthorization(toShare: [], read: [hrvType])
            await fetchLatest()
        } catch {
            print("[HRV] auth failed: \(error)")
        }
    }

    func fetchLatest() async {
        let end = Date.now
        let start = end.addingTimeInterval(-3600 * 6)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)

        let sample: HKQuantitySample? = await withCheckedContinuation { cont in
            let query = HKSampleQuery(
                sampleType: hrvType,
                predicate: predicate,
                limit: 1,
                sortDescriptors: [sort]
            ) { _, samples, _ in
                cont.resume(returning: samples?.first as? HKQuantitySample)
            }
            healthStore.execute(query)
        }

        guard let sample else { return }
        let unit = HKUnit(from: "ms")
        let value = sample.quantity.doubleValue(for: unit)
        latestHRV = value
        flowState = classify(hrv: value)
    }

    private func classify(hrv: Double) -> FlowState {
        if hrv > 80 { return .flow }
        if hrv < 50 { return .stress }
        return .normal
    }
}
