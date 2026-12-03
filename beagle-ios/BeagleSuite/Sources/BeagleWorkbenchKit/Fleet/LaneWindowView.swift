#if os(macOS)
import SwiftUI
import BeagleCore

/// Dedicated single-lane terminal window (`⌘T`), owning an independent `PTYClient` with a single
/// `PTYTerminalView` in the view hierarchy.
public struct LaneWindowView: View {
    let lane: String
    @State private var client: PTYClient

    public init(lane: String, endpoint: FleetEndpoint = FleetEndpoint()) {
        self.lane = lane
        self._client = State(initialValue: PTYClient(agent: lane, endpoint: endpoint))
    }

    private static let canvas = Color(red: 0.106, green: 0.078, blue: 0.149)   // #1b1426

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(Color.white.opacity(0.08))
            PTYTerminalView(client: client, isActive: true)
        }
        .background(Self.canvas)
        .navigationTitle(lane)
        .onAppear { client.connect() }
        .onDisappear { client.disconnect() }
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            Circle().fill(stateColor).frame(width: 7, height: 7)
            Text(lane).font(.system(.caption, design: .monospaced)).foregroundStyle(.white.opacity(0.85))
            if let t = client.title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, t != lane {
                Text(FleetTerminalsView.shortenTitle(t, maxLength: 46))
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            Spacer()
            if !client.state.isConnected && client.state != .connecting {
                Button("Reconectar") { client.connect() }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.1), in: Capsule())
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    private var stateColor: Color {
        switch client.state {
        case .connected: return Color(red: 0.20, green: 0.85, blue: 0.45)
        case .connecting, .reconnecting: return Color(red: 1.0, green: 0.76, blue: 0.27)
        case .failed: return Color(red: 0.95, green: 0.36, blue: 0.36)
        case .idle: return .gray
        }
    }
}
#endif
