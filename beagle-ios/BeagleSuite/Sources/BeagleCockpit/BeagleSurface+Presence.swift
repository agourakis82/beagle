//
//  BeagleSurface+Presence.swift
//  BeagleCockpit — Presença: the sheet behind the companion's avatar
//
//  Conversations live in the drawer (☰); HE lives behind the avatar. This sheet gathers what
//  he is carrying right now (body, last Grok signal, last work memory), the warm memory read
//  ("o que eu lembro de ti") and his tools. Operator telemetry and the Memory Lens console
//  stay out of here — they live in Configurações → Diagnóstico.
//

import SwiftUI
import BeagleCore

/// One destination the Presença sheet can hand off to. The surface presents it only after
/// this sheet finishes dismissing (same pattern as the drawer's `pendingDrawerAction`), so two
/// sheets never fight over the presentation slot.
struct PresenceHubSheet: View {
    struct Signal: Identifiable {
        let id: String
        let systemImage: String
        let tint: Color
        let title: String
        let line: String
    }

    let signals: [Signal]
    let unreadDreamInsightCount: Int
    let onSelect: (BeagleSurface.SurfaceSheet) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if signals.isEmpty {
                        Text("Nada novo comigo agora.")
                            .font(BeagleFont.subheadline.font)
                            .foregroundStyle(BeagleTheme.companionInk.opacity(0.75))
                    } else {
                        ForEach(signals) { signal in
                            HStack(alignment: .firstTextBaseline, spacing: BeagleSpacing.sm) {
                                Image(systemName: signal.systemImage)
                                    .foregroundStyle(signal.tint)
                                    .frame(width: 20)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(signal.title)
                                        .font(BeagleFont.caption.font.weight(.semibold))
                                        .foregroundStyle(BeagleTheme.textSecondary)
                                    Text(signal.line)
                                        .font(BeagleFont.subheadline.font)
                                        .foregroundStyle(BeagleTheme.companionInk)
                                        .lineLimit(3)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                } header: {
                    Text("Comigo agora")
                }

                Section {
                    row("O que eu lembro de ti", "brain.head.profile", .memory, id: "presence.memoryButton")
                }

                Section {
                    row("Síntese matinal", "sun.horizon.fill", .dailySynthesis, id: "presence.dailySynthesisButton")
                    row("Modo Fundo", "sparkle.magnifyingglass", .deepExploration, id: "presence.deepExplorationButton")
                    row(
                        "Insights da noite", "moon.stars.fill", .dreamInsights,
                        id: "presence.dreamInsightsButton",
                        badge: unreadDreamInsightCount
                    )
                    row("Dados", "chart.xyaxis.line", .agora, id: "presence.dataButton")
                    row("Trabalho", "bolt.fill", .work, id: "presence.workButton")
                    row("Projeto", "scope", .projectPicker, id: "presence.projectButton")
                } header: {
                    Text("Ferramentas")
                }
            }
            .navigationTitle("Presença")
            .navigationBarTitleDisplayModeIfAvailable(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fechar") { dismiss() }
                        .accessibilityIdentifier("presence.closeButton")
                }
            }
            .preferredColorScheme(.dark)
        }
        // Opens tall enough to show every tool (at .medium, Trabalho/Projeto sat below the
        // fold with no hint they existed).
        .presentationDetents([.fraction(0.82), .large])
        .presentationDragIndicator(.visible)
    }

    private func row(
        _ title: String,
        _ systemImage: String,
        _ destination: BeagleSurface.SurfaceSheet,
        id: String,
        badge: Int = 0
    ) -> some View {
        Button {
            onSelect(destination)
            dismiss()
        } label: {
            HStack(spacing: BeagleSpacing.sm) {
                // Fixed icon column so labels line up regardless of glyph width.
                Image(systemName: systemImage)
                    .frame(width: 28)
                Text(title)
                if badge > 0 {
                    Spacer()
                    Text("\(badge)")
                        .font(BeagleFont.caption.font.weight(.semibold))
                        .foregroundStyle(BeagleTheme.truthRemembered)
                        .accessibilityLabel("\(badge) não lidos")
                }
            }
        }
        .foregroundStyle(BeagleTheme.companionInk.opacity(0.9))
        .accessibilityIdentifier(id)
    }
}

extension BeagleSurface {
    /// What he is carrying right now, in his vocabulary. Only signals that actually exist
    /// are shown — an empty section says so instead of inventing a state.
    var presenceSignals: [PresenceHubSheet.Signal] {
        var out: [PresenceHubSheet.Signal] = []
        if let body = bodyContextLine {
            out.append(.init(id: "body", systemImage: "waveform.path.ecg", tint: BeagleTheme.memoryGrounded,
                             title: "Do teu corpo", line: body))
        }
        if let grok = latestGrokImportLine {
            out.append(.init(id: "grok", systemImage: "arrow.down.circle", tint: BeagleTheme.truthObserved,
                             title: "Último sinal do Grok", line: grok))
        }
        if let work = latestAgentWriteLine {
            out.append(.init(id: "work", systemImage: "square.and.pencil", tint: BeagleTheme.truthRemembered,
                             title: "Última memória de trabalho", line: work))
        }
        return out
    }
}

// MARK: - Living shell background

struct ShellPresenceGradient: View {
    let presence: BeaglePresenceState
    let cognitivePosture: CognitivePosture
    @State private var phase: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        MeshGradient(
            width: 3, height: 3,
            points: animatedPoints,
            colors: gradientColors
        )
        .ignoresSafeArea()
        .onAppear {
            guard !reduceMotion, !ProcessInfo.processInfo.arguments.contains("--ui-testing") else { return }
            withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) {
                phase = 1
            }
        }
    }

    private var animatedPoints: [SIMD2<Float>] {
        let d: Float = reduceMotion ? 0 : Float(phase) * 0.07
        return [
            SIMD2(0,     0),       SIMD2(0.5,     0),        SIMD2(1,     0),
            SIMD2(0+d,   0.5-d),   SIMD2(0.5+d,   0.5+d),    SIMD2(1-d,   0.5+d),
            SIMD2(0,     1),       SIMD2(0.5,     1),        SIMD2(1,     1)
        ]
    }

    // Dark-only living shell: deep void base with a state-tinted glow at the top.
    // No black overlay (the old one muted it to death); `.glow` is now `.clear`
    // post-redesign, so the presence color comes from `.tint`.
    private var gradientColors: [Color] {
        let tint = presence.tint
        let deep = Color(red: 0.02, green: 0.03, blue: 0.07)
        return [
            tint.opacity(0.28), tint.opacity(0.10), Color(white: 0.045),
            tint.opacity(0.12), Color(white: 0.035), tint.opacity(0.14),
            deep,               deep,                Color(white: 0.03)
        ]
    }
}
