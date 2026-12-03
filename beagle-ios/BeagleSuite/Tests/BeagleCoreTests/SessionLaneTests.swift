import Foundation
import Testing
@testable import BeagleCore

/// Pure resolution rules for the lane displayed in Session.
@Suite
struct SessionLaneTests {

    @Test func withoutSelectionFollowsRoster() {
        #expect(SessionLane.resolvedLane(roster: ["codex-4", "loom-1"], selectedLane: nil) == "codex-4")
    }

    @Test func emptyRosterFallsBackToSeed() {
        #expect(SessionLane.resolvedLane(roster: [], selectedLane: nil) == FleetEndpoint.loomdLanes.first)
    }

    @Test func operatorSelectionOverridesRosterFirstElement() {
        #expect(SessionLane.resolvedLane(roster: ["loom-1", "codex-4"], selectedLane: "codex-4") == "codex-4")
    }

    @Test func lateArrivingRosterDoesNotOverwriteOperatorSelection() {
        let before = SessionLane.resolvedLane(roster: FleetEndpoint.loomdLanes, selectedLane: nil)
        #expect(before == FleetEndpoint.loomdLanes.first)

        let selected = "codex-4"
        #expect(SessionLane.resolvedLane(roster: FleetEndpoint.loomdLanes, selectedLane: selected) == "codex-4")

        #expect(SessionLane.resolvedLane(roster: ["loom-1", "codex-4", "codex-7"], selectedLane: selected) == "codex-4")
        #expect(SessionLane.resolvedLane(roster: ["codex-7", "loom-1", "codex-4"], selectedLane: selected) == "codex-4")
    }

    @Test func selectionAbsentFromRosterFallsBackToRoster() {
        #expect(SessionLane.resolvedLane(roster: ["loom-1", "codex-4"], selectedLane: "codex-9") == "loom-1")
    }
}
