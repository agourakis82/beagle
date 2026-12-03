//
//  CatalogStore.swift
//  BeagleCore
//
//  Observation-framework reactive catalog store.
//
//  Usage:
//    @State var catalog = CatalogStore()
//    Task { await catalog.refresh() }
//

import Foundation
import Observation

@Observable
@MainActor
public final class CatalogStore {
    public private(set) var executive: Truthful<ExecutiveCatalog> = .declared(ExecutiveCatalog(generatedAt: nil, projects: [], projectPosturePolicy: nil))
    public private(set) var posturePolicy: Truthful<PosturePolicy> = .declared(PosturePolicy(title: nil, coreRule: nil, postureDefinitions: nil, counts: nil))
    public private(set) var isLoading: Bool = false

    private let client: CockpitClient

    public init(client: CockpitClient = .shared) {
        self.client = client
    }

    public func refresh() async {
        isLoading = true
        defer { isLoading = false }
        async let catalogTask = client.catalog()
        async let policyTask = client.posturePolicy()
        executive = await catalogTask
        posturePolicy = await policyTask
    }

    public var projects: [Project] {
        executive.value?.projects ?? []
    }

    public var alwaysOnProjects: [Project] {
        projects.filter { $0.posture == .alwaysOn }
    }

    /// The primary project — first always-on, or first project overall.
    public var primaryProject: Project? {
        alwaysOnProjects.first ?? projects.first
    }

    public var warmProjects: [Project] {
        projects.filter { $0.posture == .warm }
    }

    public var coldProjects: [Project] {
        projects.filter { $0.posture == .cold }
    }

    public var postureCounts: PostureCounts {
        executive.value?.projectPosturePolicy?.counts
            ?? posturePolicy.value?.counts
            ?? .empty
    }
}
