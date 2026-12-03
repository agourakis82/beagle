import AppIntents
import BeagleCore
import CoreSpotlight
import Observation
import SwiftUI

/// A rebuildable index of the cluster's recent public memory episodes.
struct MemorySearchEntity: IndexedEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Memory")
    static let defaultQuery = MemorySearchQuery()

    let id: String
    let title: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)")
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = defaultAttributeSet
        attributes.title = title
        attributes.contentDescription = "Memory in Beagle"
        return attributes
    }
}

struct MemorySearchQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [MemorySearchEntity] {
        let episodes = try await MemorySearchIndex.episodes()
        return identifiers.compactMap { id in
            episodes.first { $0.id == id }.map {
                MemorySearchEntity(id: $0.id, title: $0.title ?? "Memory")
            }
        }
    }

    func suggestedEntities() async throws -> [MemorySearchEntity] {
        try await MemorySearchIndex.episodes().map {
            MemorySearchEntity(id: $0.id, title: $0.title ?? "Memory")
        }
    }
}

struct OpenMemoryIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Memory"
    @Parameter(title: "Memory") var target: MemorySearchEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        MemorySearchNavigation.shared.episodeID = target.id
        return .result()
    }
}

@MainActor
@Observable
final class MemorySearchNavigation {
    static let shared = MemorySearchNavigation()
    var episodeID: String?
}

enum MemorySearchIndex {
    @MainActor private static var isRefreshing = false
    enum LookupError: LocalizedError {
        case unavailable
        var errorDescription: String? { "The cluster could not be reached. Try again when connected." }
    }

    static func episodes() async throws -> [MemoryEpisode] {
        let result = await BeagleClient.shared.memoryGraphRecent(limit: 50)
        guard let value = result.value else { throw LookupError.unavailable }
        // Spotlight is system-visible. Only records explicitly marked public are donated.
        return value.episodes.filter { $0.privacyClass == "public" }
    }

    @MainActor
    static func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let records = try await episodes()
            let entities = records.map { MemorySearchEntity(id: $0.id, title: $0.title ?? "Memory") }
            // This is a bounded recent-record index, not a full archive.
            try await CSSearchableIndex.default().deleteAppEntities(ofType: MemorySearchEntity.self)
            try await CSSearchableIndex.default().indexAppEntities(entities)
        } catch {
            // Do not replace the existing projection with an empty index during an outage.
        }
    }
}

struct MemorySearchDetailView: View {
    let episodeID: String
    @Environment(\.dismiss) private var dismiss
    @State private var episode: MemoryEpisode?
    @State private var status = "Loading memory…"

    var body: some View {
        NavigationStack {
            Form {
                if let episode {
                    Text(episode.title ?? "Memory").font(.headline)
                    LabeledContent("Source", value: episode.source)
                    LabeledContent("Created", value: episode.createdAt)
                    LabeledContent("Reference", value: episode.sourceRef)
                    if !episode.tags.isEmpty {
                        Text(episode.tags.joined(separator: ", "))
                    }
                } else {
                    Text(status)
                    Button("Retry") { Task { await load() } }
                }
            }
            .navigationTitle("Memory")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .task(id: episodeID) { await load() }
    }

    private func load() async {
        do {
            let records = try await MemorySearchIndex.episodes()
            episode = records.first { $0.id == episodeID }
            if episode == nil {
                status = "This memory is no longer in the recent public index."
                try? await CSSearchableIndex.default().deleteAppEntities(
                    identifiedBy: [episodeID], ofType: MemorySearchEntity.self
                )
            }
        } catch {
            status = error.localizedDescription
        }
    }
}
