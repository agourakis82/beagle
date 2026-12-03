import Foundation

/// Pure selection rule deciding which lane `SessionView` displays, reconciling:
/// 1. the seeded fallback (`FleetEndpoint.loomdLanes`),
/// 2. the live server roster (`FleetStateStore.loomdRoster`), and
/// 3. the operator's explicit choice (`selectedLane`), falling back to the roster if removed.
public enum SessionLane {

    /// Resolves the active session lane from `roster` and optional operator `selectedLane`.
    public static func resolvedLane(roster: [String], selectedLane: String?) -> String {
        let fallback = roster.first ?? FleetEndpoint.loomdLanes.first ?? "loom-1"
        guard let selectedLane, roster.contains(selectedLane) else { return fallback }
        return selectedLane
    }
}
