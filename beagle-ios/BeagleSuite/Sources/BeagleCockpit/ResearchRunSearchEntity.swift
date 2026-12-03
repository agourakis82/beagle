import AppIntents
import BeagleCore
import CoreSpotlight
import Observation
import SwiftUI

// MARK: - Canonical Research Run Spotlight Entity (Backed by GET /api/mobile/v1/runs/:runId)

struct ResearchRunSearchEntity: IndexedEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Research Run")
    static let defaultQuery = ResearchRunSearchQuery()

    let id: String
    let campaignName: String
    let projectSlug: String
    let status: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(campaignName)",
            subtitle: "\(projectSlug) · \(status)"
        )
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = defaultAttributeSet
        attributes.title = campaignName
        attributes.contentDescription = "Beagle research run (\(projectSlug) · \(status))"
        return attributes
    }
}

struct ResearchRunSearchQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ResearchRunSearchEntity] {
        var resolved: [ResearchRunSearchEntity] = []
        var staleIDs: [String] = []

        for id in identifiers {
            switch await CockpitClient.shared.lookupCanonicalResearchRun(runId: id) {
            case .found(let run):
                resolved.append(
                    ResearchRunSearchEntity(
                        id: run.runId,
                        campaignName: run.campaignName,
                        projectSlug: run.projectSlug,
                        status: run.status
                    )
                )
            case .deleted, .notFound:
                staleIDs.append(id)
            case .unavailable(let reason):
                throw ResearchRunSearchIndex.LookupError.unavailable(reason)
            }
        }

        if !staleIDs.isEmpty {
            try? await CSSearchableIndex.default().deleteAppEntities(
                identifiedBy: staleIDs,
                ofType: ResearchRunSearchEntity.self
            )
        }
        return resolved
    }

    func suggestedEntities() async throws -> [ResearchRunSearchEntity] {
        []
    }
}

struct OpenResearchRunIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Research Run"
    @Parameter(title: "Research Run") var target: ResearchRunSearchEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        ResearchRunSearchNavigation.shared.runID = target.id
        return .result()
    }
}

@MainActor
@Observable
final class ResearchRunSearchNavigation {
    static let shared = ResearchRunSearchNavigation()
    var runID: String?
}

enum ResearchRunSearchIndex {
    enum LookupError: LocalizedError {
        case unavailable(String)
        var errorDescription: String? {
            switch self {
            case .unavailable(let reason):
                return "Research run unavailable while offline (\(reason))."
            }
        }
    }

    static func donate(
        runId: String,
        campaignName: String,
        projectSlug: String,
        status: String
    ) async {
        let entity = ResearchRunSearchEntity(
            id: runId,
            campaignName: campaignName,
            projectSlug: projectSlug,
            status: status
        )
        try? await CSSearchableIndex.default().indexAppEntities([entity])
    }
}

struct ResearchRunSearchDetailView: View {
    let runID: String
    @Environment(\.dismiss) private var dismiss
    @State private var run: CanonicalResearchRunRecord?
    @State private var statusMessage = "Consultando run canônico no cluster…"

    var body: some View {
        NavigationStack {
            Form {
                if let run {
                    Text(run.campaignName).font(.headline)
                    LabeledContent("Run ID", value: run.runId)
                    LabeledContent("Projeto", value: run.projectSlug)
                    LabeledContent("Status", value: run.status)
                    if let phase = run.phase, !phase.isEmpty {
                        LabeledContent("Fase", value: phase)
                    }
                    LabeledContent("Progresso", value: "\(run.stepCurrent) / \(run.stepTotal)")
                    if let startedAt = run.startedAt {
                        LabeledContent("Início", value: startedAt)
                    }
                    if let completedAt = run.completedAt {
                        LabeledContent("Conclusão", value: completedAt)
                    }
                    if let error = run.error, !error.isEmpty {
                        Text(error).foregroundStyle(.red)
                    }
                } else {
                    Text(statusMessage)
                    Button("Tentar novamente") { Task { await load() } }
                }
            }
            .navigationTitle("Research Run")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fechar") { dismiss() }
                }
            }
        }
        .task(id: runID) { await load() }
    }

    private func load() async {
        switch await CockpitClient.shared.lookupCanonicalResearchRun(runId: runID) {
        case .found(let record):
            run = record
        case .deleted:
            run = nil
            statusMessage = "Este run científico foi removido do cluster."
            try? await CSSearchableIndex.default().deleteAppEntities(
                identifiedBy: [runID],
                ofType: ResearchRunSearchEntity.self
            )
        case .notFound:
            run = nil
            statusMessage = "Run científico não encontrado no índice canônico."
            try? await CSSearchableIndex.default().deleteAppEntities(
                identifiedBy: [runID],
                ofType: ResearchRunSearchEntity.self
            )
        case .unavailable(let reason):
            statusMessage = "Cluster indisponível no momento (\(reason))."
        }
    }
}
