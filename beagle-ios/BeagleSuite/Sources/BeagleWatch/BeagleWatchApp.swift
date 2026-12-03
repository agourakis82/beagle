//
//  BeagleWatchApp.swift
//  BeagleWatch
//
//  watchOS 26 companion — your exocortex on the wrist.
//

import SwiftUI
import BeagleCore

@main
struct BeagleWatchApp: App {
    @State private var catalog = CatalogStore()
    @State private var hrv = HRVMonitor()

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(catalog)
                .environment(hrv)
                .task {
                    #if canImport(WatchConnectivity)
                    WatchExocortexBridge.shared.activate()
                    #endif
                    await catalog.refresh()
                    await hrv.start()
                }
        }
    }
}
