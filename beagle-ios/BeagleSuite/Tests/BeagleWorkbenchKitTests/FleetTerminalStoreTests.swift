#if os(iOS) || os(macOS)
import Testing
@testable import BeagleCore
@testable import BeagleWorkbenchKit
import Foundation

@Suite
struct FleetTerminalStoreTests {

    @Test @MainActor func terminalRosterExcludesLoomdProtocolLane() {
        let store = FleetTerminalStore()
        #expect(store.agents == FleetEndpoint.terminalAgents)
        #expect(!store.agents.contains("loom-1"))
        #expect(store.agents.contains("claude-1"))
    }

    @Test @MainActor func savedNonTerminalAgentIsNotRestored() {
        let key = "fleetLastAgent"
        let previous = UserDefaults.standard.string(forKey: key)
        defer {
            if let previous { UserDefaults.standard.set(previous, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }

        UserDefaults.standard.set("loom-1", forKey: key)
        #expect(FleetTerminalStore().activeAgent != "loom-1")

        UserDefaults.standard.set("codex-2", forKey: key)
        #expect(FleetTerminalStore().activeAgent == "codex-2")
    }

    @Test @MainActor func openingNonTerminalLaneDoesNotCreateClient() {
        let store = FleetTerminalStore()
        let before = store.activeAgent
        store.open("loom-1")
        #expect(store.activeAgent == before)
        #expect(store.clients["loom-1"] == nil)
    }

    @Test @MainActor func disconnectCancelsInFlightReconnectAndDoesNotResurrectSession() async throws {
        let endpoint = FleetEndpoint(host: "127.0.0.1", scheme: "ws", token: "test-token")
        let client = PTYClient(agent: "claude-1", endpoint: endpoint)

        client.connect()
        #expect(client.state == .connecting)

        try await Task.sleep(for: .milliseconds(150))
        client.disconnect()
        #expect(client.state == .idle)

        try await Task.sleep(for: .milliseconds(1150))
        #expect(client.state == .idle)
    }

    @Test func spatialAgentDeckSnapshotSharedBetweenCoreAndWorkbench() {
        let deck = SpatialAgentDeckSnapshot.fallback(
            projectSlug: "sounio",
            laneTitles: ["Claude/Codex", "Shell"]
        )
        #expect(deck.projectSlug == "sounio")
        #expect(deck.lanes.count == 2)
        #expect(deck.lanes[0].kind == "agent")
        #expect(deck.lanes[1].kind == "human")
    }
}
#endif
