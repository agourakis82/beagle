//
//  WatchRootView.swift
//  BeagleWatch
//
//  Root TabView and watch surfaces (Flow, Pulse, Cluster, Dashboard, Capture).
//

import SwiftUI
import BeagleCore

// MARK: - Root

struct WatchRootView: View {
    @Environment(CatalogStore.self) private var catalog

    var body: some View {
        TabView {
            FlowView()
                .tabItem { Label("Flow", systemImage: "heart.fill") }

            PulseView()
                .tabItem { Label("Pulse", systemImage: "waveform.path") }

            ClusterHealthView()
                .tabItem { Label("Cluster", systemImage: "server.rack") }

            WatchDashboardView()
                .tabItem { Label("Dashboard", systemImage: "gauge.medium") }

            QuickCaptureView()
                .tabItem { Label("Capture", systemImage: "thought.bubble") }
        }
    }
}

// MARK: - Flow View (the emotional core)

/// Your cognitive state. How are you feeling? The watch knows.
struct FlowView: View {
    @Environment(HRVMonitor.self) private var hrv

    var body: some View {
        VStack(spacing: 12) {
            Text(flowGreeting)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .tracking(0.5)

            Text(String(format: "%.0f", hrv.latestHRV))
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .foregroundStyle(flowColor)

            Text("ms")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .offset(y: -4)

            Text(hrv.flowState.rawValue.uppercased())
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(flowColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(flowColor.opacity(0.15))
                )

            Text(flowMessage)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
        }
        .containerBackground(for: .tabView) {
            flowGradient
        }
    }

    private var flowColor: Color {
        switch hrv.flowState {
        case .flow:    return BeagleTheme.truthObserved
        case .normal:  return BeagleTheme.textData
        case .stress:  return BeagleTheme.postureWarm
        case .unknown: return BeagleTheme.textTertiary
        }
    }

    private var flowGreeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<10:  return "MORNING"
        case 10..<17: return "FOCUS"
        case 17..<22: return "EVENING"
        default:      return "REST"
        }
    }

    private var flowMessage: String {
        switch hrv.flowState {
        case .flow:    return "Deep flow. Protect this state."
        case .normal:  return "Steady. Good for thinking."
        case .stress:  return "Elevated stress. Take a breath."
        case .unknown: return "Measuring..."
        }
    }

    private var flowGradient: some View {
        LinearGradient(
            colors: [
                flowColor.opacity(0.15),
                Color(white: 0.05),
                Color(white: 0.03)
            ],
            startPoint: .top, endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}

// MARK: - Pulse View (cluster glance)

/// Your platform's heartbeat. One glance tells you everything is OK.
struct PulseView: View {
    @Environment(CatalogStore.self) private var catalog

    var body: some View {
        VStack(spacing: 10) {
            TruthBadge(catalog.executive.mode)

            let counts = catalog.postureCounts

            VStack(spacing: 6) {
                postureRow(count: counts.alwaysOn, label: "alive", color: BeagleTheme.postureOn, pulse: true)
                postureRow(count: counts.warm, label: "warm", color: BeagleTheme.postureWarm, pulse: false)
                postureRow(count: counts.cold, label: "resting", color: BeagleTheme.postureCold, pulse: false)
            }

            Text("\(counts.totalProjects) surfaces")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)

            Button {
                Task { await catalog.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .tint(BeagleTheme.truthObserved)
        }
        .containerBackground(for: .tabView) {
            LinearGradient(
                colors: [
                    BeagleTheme.truthObserved.opacity(catalog.executive.mode == .observed ? 0.1 : 0.02),
                    Color(white: 0.03)
                ],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
        }
    }

    private func postureRow(count: Int, label: String, color: Color, pulse: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .shadow(color: pulse ? color.opacity(0.4) : .clear, radius: 3)

            Text("\(count)")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(color)

            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Spacer()
        }
    }
}

// MARK: - Quick Capture View

struct QuickCaptureView: View {
    @Environment(HRVMonitor.self) private var hrv
    @State private var draftText = ""
    @State private var capturedText: String?
    @State private var isCaptured = false

    var body: some View {
        VStack(spacing: 12) {
            if let text = capturedText {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(BeagleTheme.truthObserved)

                    Text("Captured")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BeagleTheme.truthObserved)

                    Text(text)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)

                    Text("Cluster memory queued")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "thought.bubble")
                        .font(.system(size: 28))
                        .foregroundStyle(BeagleTheme.truthRemembered)

                    Text("Quick Thought")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)

                    Text("Tap to dictate. Your thought flows into the exocortex.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)

                    TextField("Dictate thought", text: $draftText)
                        .font(.system(size: 12))
                        .textInputAutocapitalization(.sentences)

                    Button {
                        submitCapture()
                    } label: {
                        Label("Speak", systemImage: "mic.fill")
                    }
                    .buttonStyle(.bordered)
                    .tint(BeagleTheme.truthRemembered)
                    .disabled(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .sensoryFeedback(.success, trigger: isCaptured)
        .containerBackground(for: .tabView) {
            LinearGradient(
                colors: [
                    (capturedText != nil ? BeagleTheme.truthObserved : BeagleTheme.truthRemembered).opacity(0.08),
                    Color(white: 0.03)
                ],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
        }
    }

    private func submitCapture() {
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        capturedText = text
        isCaptured.toggle()
        draftText = ""
        let bodySummary = "watch_hrv=\(Int(hrv.latestHRV.rounded()))ms flow_state=\(hrv.flowState.rawValue)"
        Task {
            #if canImport(WatchConnectivity)
            let sentToPhone = await WatchExocortexBridge.shared.sendCapture(
                WatchExocortexCapture(text: text, bodySummary: bodySummary)
            )
            if !sentToPhone {
                _ = await BeagleClient.shared.captureThought(text: "\(text)\n\n[\(bodySummary)]", source: "apple-watch")
            }
            #else
            _ = await BeagleClient.shared.captureThought(text: "\(text)\n\n[\(bodySummary)]", source: "apple-watch")
            #endif
        }
    }
}

// MARK: - Cluster Health View

struct ClusterHealthView: View {
    @Environment(CatalogStore.self) private var catalog
    @State private var store: ProjectStore?
    @State private var nodes: [ClusterNode] = []

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Text("CLUSTER")
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(1)
                    .foregroundStyle(.tertiary)

                if nodes.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "server.rack")
                            .font(.system(size: 24))
                            .foregroundStyle(.tertiary)
                        Text("Loading...")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 8)
                } else {
                    let healthy = nodes.filter { $0.healthy == true }.count
                    HStack(spacing: 4) {
                        Text("\(healthy)/\(nodes.count)")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(healthy == nodes.count ? BeagleTheme.truthObserved : BeagleTheme.postureWarm)
                        Text("healthy")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 38))], spacing: 8) {
                        ForEach(nodes) { node in
                            VStack(spacing: 3) {
                                Circle()
                                    .fill(node.healthy == true ? BeagleTheme.truthObserved : BeagleTheme.stateError)
                                    .frame(width: 12, height: 12)
                                    .shadow(
                                        color: (node.healthy == true ? BeagleTheme.truthObserved : BeagleTheme.stateError).opacity(0.4),
                                        radius: 4
                                    )

                                Text(node.hostname ?? node.name ?? "?")
                                    .font(.system(size: 8))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(.horizontal, 4)

                    let roles = Dictionary(grouping: nodes, by: { $0.role ?? "unknown" })
                    ForEach(Array(roles.keys.sorted()), id: \.self) { role in
                        let count = roles[role]?.count ?? 0
                        let healthyInRole = roles[role]?.filter { $0.healthy == true }.count ?? 0
                        HStack(spacing: 4) {
                            Text(role)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(healthyInRole)/\(count)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(healthyInRole == count ? BeagleTheme.truthObserved : BeagleTheme.postureWarm)
                        }
                        .padding(.horizontal, 8)
                    }
                }
            }
        }
        .containerBackground(for: .tabView) {
            let allHealthy = !nodes.isEmpty && nodes.allSatisfy { $0.healthy == true }
            LinearGradient(
                colors: [
                    (allHealthy ? BeagleTheme.truthObserved : BeagleTheme.postureWarm).opacity(nodes.isEmpty ? 0.02 : 0.08),
                    Color(white: 0.03)
                ],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
        }
        .task {
            let slug = catalog.primaryProject?.projectSlug ?? "sounio"
            let projectStore = ProjectStore(slug: slug)
            store = projectStore
            await projectStore.refresh()
            nodes = projectStore.clusterSummary.value?.nodes ?? []
        }
    }
}

// MARK: - Watch Dashboard View

struct WatchDashboardView: View {
    @Environment(CatalogStore.self) private var catalog
    @State private var store: ProjectStore?
    @State private var cognitive = CognitiveStore()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("DASHBOARD")
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(1)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)

                dashboardRow(
                    icon: "flask.fill",
                    label: "Jobs",
                    value: "\(cognitive.activeJobs.filter(\.isRunning).count) running",
                    color: cognitive.activeJobs.contains(where: \.isRunning) ? BeagleTheme.postureWarm : BeagleTheme.textTertiary
                )

                if let runtime = store?.inference.value {
                    dashboardRow(
                        icon: "cpu",
                        label: "Inference",
                        value: runtime.reachable == true ? "\(runtime.models?.count ?? 0) models" : "offline",
                        color: runtime.reachable == true ? BeagleTheme.truthObserved : BeagleTheme.textTertiary
                    )
                }

                dashboardRow(
                    icon: "leaf.fill",
                    label: "Thoughts",
                    value: "\(cognitive.recentThoughts.count) captured",
                    color: cognitive.recentThoughts.isEmpty ? BeagleTheme.textTertiary : BeagleTheme.truthObserved
                )

                if let sessions = cognitive.state.value?.agentSessions {
                    let running = sessions.filter(\.isRunning)
                    dashboardRow(
                        icon: "sparkles",
                        label: "Agents",
                        value: running.isEmpty ? "none active" : "\(running.count) live",
                        color: running.isEmpty ? BeagleTheme.textTertiary : BeagleTheme.truthObserved
                    )
                }

                if let project = catalog.primaryProject, let branch = project.branch {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Branch")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.tertiary)
                        Text(branch)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 4)
                }
            }
            .padding(.horizontal, 4)
        }
        .containerBackground(for: .tabView) {
            LinearGradient(
                colors: [
                    BeagleTheme.truthRemembered.opacity(0.06),
                    Color(white: 0.03)
                ],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
        }
        .task {
            let slug = catalog.primaryProject?.projectSlug ?? "sounio"
            let projectStore = ProjectStore(slug: slug)
            store = projectStore
            async let p: () = projectStore.refresh()
            async let c: () = cognitive.refresh()
            _ = await (p, c)
        }
    }

    private func dashboardRow(icon: String, label: String, value: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(color)
                .frame(width: 16)

            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            Spacer()

            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 4)
    }
}
