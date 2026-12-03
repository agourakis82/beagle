#if os(iOS) || os(macOS)
import SwiftUI
import BeagleCore

// MARK: - Shelf lane card

struct LaneCard: View {
    let lane: LaneSnapshot
    /// A lane on the shelf sits physically higher — elevation is the second encoding of state.
    let raised: Bool
    /// An action for THIS lane is on the wire.
    let busy: Bool
    /// Why the last action did not happen. Shown on the card, never as a global toast.
    let note: String?
    let onApprove: () -> Void
    let onAnswer: () -> Void
    let onInterrupt: () -> Void
    let onIsolate: () -> Void
    let onOpen: () -> Void

    @State private var breathing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            if lane.state == .waiting {
                if !cardApproval.isEmpty { decisionSection }
            } else if !lane.detail.isEmpty {
                evidence
            }
            if !lane.peek.isEmpty && lane.state != .waiting { peekWell }
            if !lane.isAbsent { actions }
            if let note { refusal(note) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fleetGlass(tint: raised ? hue : nil, frosted: lane.state == .stuck)
        .shadow(color: .black.opacity(raised ? 0.45 : 0.18), radius: raised ? 18 : 6, y: raised ? 8 : 2)
        .contentShape(Rectangle())
        .onTapGesture { if lane.hasTerminal { onOpen() } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(lane.title), \(lane.presenceLabel), \(lane.confidenceLabel)"
            + "\(SessionStore.accessibilityCostSuffix(lane)). \(lane.detail)"
        )
    }

    private var header: some View {
        HStack(spacing: 10) {
            lamp
            Text(lane.title)
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(.white)
            Text(lane.presenceLabel)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.6))
            if let chip = SessionStore.costChip(lane) {
                Text(chip.displayText)
                    .font(.caption2)
                    .foregroundStyle(chip.isStale ? Color.orange : Color.white.opacity(0.6))
            }
            Spacer()
            truthBadge
        }
    }

    /// Light + glyph: two of the three state encodings in one mark.
    private var lamp: some View {
        ZStack {
            Circle()
                .fill(hue.opacity(lane.state == .idle ? 0.35 : 0.9))
                .frame(width: 10, height: 10)
                .shadow(color: hue.opacity(lane.state == .waiting ? 0.9 : 0.35), radius: lane.state == .waiting ? 7 : 3)
                .scaleEffect(breathing && lane.state == .running ? 1.25 : 1.0)
                .animation(
                    lane.state == .running
                        ? .easeInOut(duration: 1.6).repeatForever(autoreverses: true)
                        : .default,
                    value: breathing
                )
            Text(lane.state.glyph)
                .font(.system(size: 7, weight: .black))
                .foregroundStyle(Self.glyphInk)
                .opacity(0.9)
        }
        .onAppear { breathing = true }
    }

    private static let glyphInk = Color(red: 0.043, green: 0.055, blue: 0.086)

    private var truthBadge: some View {
        HStack(spacing: 5) {
            provenanceDot
            observationAge
        }
    }

    private var provenanceDot: some View {
        Text(lane.confidence.glyph)
            .font(.system(size: 8, weight: .black))
            .foregroundStyle(
                lane.confidence == .exact
                    ? BeagleTheme.truthObserved
                    : BeagleTheme.truthDeclared
            )
            .accessibilityHidden(true)
    }

    private var observationAge: some View {
        Group {
            if lane.observedAt == nil {
                Text("não observado")
                    .foregroundStyle(BeagleTheme.truthDeclared)
            } else if lane.isStale() {
                Text("leitura antiga")
                    .foregroundStyle(.orange)
            } else if let at = lane.observedAt {
                Text(at, style: .relative)
                    .foregroundStyle(BeagleTheme.truthObserved.opacity(0.8))
            }
        }
        .font(.system(.caption2, weight: .medium).monospacedDigit())
    }

    private var cardApproval: SessionStore.CardApprovalModel { SessionStore.cardApprovalModel(lane) }

    private var decisionSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title = cardApproval.title {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    if let reversible = cardApproval.isReversible {
                        Text(reversible ? "reversível por git" : "não se desfaz")
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color.white.opacity(0.10)))
                            .foregroundStyle(reversible ? Color.white.opacity(0.7) : Color.orange)
                    }
                    Spacer(minLength: 0)
                }
            }
            switch cardApproval.evidence {
            case .diff(let patch):
                DiffView(patch: patch)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)))
            case .text:
                evidence
            case .none:
                EmptyView()
            }
        }
    }

    private var register: SessionStore.EvidenceRegister {
        SessionStore.evidenceRegister(loomdKind: lane.loomdKind, confidence: lane.confidence)
    }

    private var evidence: some View {
        Text(lane.detail)
            .font(.system(.subheadline, design: register == .speech ? .serif : .monospaced))
            .foregroundStyle(.white.opacity(lane.state == .waiting ? 0.95 : 0.6))
            .lineLimit(lane.state == .waiting ? 4 : 1)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, lane.state == .waiting ? 7 : 0)
            .padding(.horizontal, lane.state == .waiting ? 10 : 0)
            .background(
                lane.state == .waiting
                    ? RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35))
                    : nil
            )
    }

    private var peekWell: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(lane.peek.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.30)))
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if lane.state == .waiting {
                if lane.approve.key != nil || lane.pendingApproval {
                    Button(action: onApprove) {
                        Label("Aprovar", systemImage: "return")
                            .font(.system(.subheadline, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(hue)
                } else {
                    Button(action: onAnswer) {
                        Label("Responder", systemImage: "text.bubble")
                            .font(.system(.subheadline, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(hue)
                }
            }
            if busy {
                ProgressView().controlSize(.small)
                    .accessibilityLabel("enviando")
            }
            Spacer()

            if lane.state == .waiting || lane.state == .running {
                Button(action: onInterrupt) { Image(systemName: "escape") }
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.horizontal, 5).padding(.vertical, 3)
                    .contentShape(Rectangle())
                    .help("Interromper (Esc)")
                    .accessibilityLabel("Interromper")
            }
            if lane.isIsolatable {
                Button(action: onIsolate) { Image(systemName: "arrow.branch") }
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.horizontal, 5).padding(.vertical, 3)
                    .contentShape(Rectangle())
                    .help("Isolar em /workspace/.wt/\(lane.sid). Reinicia o agente ali — o contexto dele se perde.")
                    .accessibilityLabel("Isolar em worktree")
            }
            if lane.hasTerminal {
                Button(action: onOpen) { Image(systemName: "macwindow") }
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.horizontal, 5).padding(.vertical, 3)
                    .contentShape(Rectangle())
                    .help("Abrir o terminal de \(lane.sid)")
                    .accessibilityLabel("Abrir lane")
            } else {
                Text(lane.noTerminalReason)
                    .font(.caption2).foregroundStyle(.white.opacity(0.4))
            }
        }
        .disabled(busy)
        .padding(.top, 2)
    }

    private func refusal(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption2)
                .foregroundStyle(Color(red: 1.00, green: 0.64, blue: 0.30))
            Text(message)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.32)))
    }

    private var hue: Color { BeagleTheme.familyColor(lane.family) }
}

// MARK: - Working lane row

struct LaneRow: View {
    let lane: LaneSnapshot
    let busy: Bool
    let onOpen: () -> Void
    @State private var hover = false

    private var rowModel: SessionStore.PeripheralLaneRowModel { SessionStore.peripheralRowModel(lane) }

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(hue).frame(width: 7, height: 7)

            Text(lane.sid)
                .font(.system(size: 12, weight: .semibold, design: .default))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .frame(minWidth: 74, alignment: .leading)

            if let anomaly = rowModel.presenceAnomaly {
                Text(anomaly)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }

            if let preview = rowModel.preview {
                Text(preview)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Spacer(minLength: 0)
            }

            if busy { ProgressView().controlSize(.mini) }

            if let at = rowModel.staleObservedAt {
                Text(at, style: .relative)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.58))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(hover ? 0.08 : 0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .fill(hue.opacity(0.5))
                .frame(width: 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        )
        .contentShape(Rectangle())
        .onTapGesture { if lane.hasTerminal { onOpen() } }
        .onHover { hover = $0 }
        .help(lane.hasTerminal ? "Abrir o terminal de \(lane.sid)" : lane.noTerminalReason)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(lane.sid), \(lane.presenceLabel), \(lane.confidenceLabel)"
            + SessionStore.accessibilityCostSuffix(lane)
        )
    }

    private var hue: Color { BeagleTheme.familyColor(lane.family) }
}

// MARK: - Resting lane chip

struct LaneChip: View {
    let lane: LaneSnapshot
    let onOpen: () -> Void
    @State private var hover = false

    private var rowModel: SessionStore.PeripheralLaneRowModel { SessionStore.peripheralRowModel(lane) }

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(BeagleTheme.familyColor(lane.family).opacity(0.5))
                .frame(width: 5, height: 5)

            Text(lane.sid)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(hover ? 0.85 : 0.5))
                .lineLimit(1)

            if let anomaly = rowModel.presenceAnomaly {
                Text(anomaly)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
            }

            if let at = rowModel.staleObservedAt {
                Text(at, style: .relative)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 2)
        .contentShape(Rectangle())
        .onTapGesture { if lane.hasTerminal { onOpen() } }
        .onHover { hover = $0 }
        .help(lane.hasTerminal ? "Abrir o terminal de \(lane.sid)" : lane.noTerminalReason)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(lane.sid), \(lane.presenceLabel), \(lane.confidenceLabel)"
            + SessionStore.accessibilityCostSuffix(lane)
        )
    }
}

// MARK: - The glass stratum

/// Flattens Metal `glassEffect` into an opaque panel so `ImageRenderer` snapshots can rasterize it.
struct FleetFlatGlassKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var fleetFlatGlass: Bool {
        get { self[FleetFlatGlassKey.self] }
        set { self[FleetFlatGlassKey.self] = newValue }
    }
}

private struct FleetGlassModifier: ViewModifier {
    let tint: Color?
    let frosted: Bool
    @Environment(\.fleetFlatGlass) private var flat

    private var edge: some View {
        RoundedRectangle(cornerRadius: 16)
            .strokeBorder(tint?.opacity(0.55) ?? Color.white.opacity(0.08),
                          lineWidth: tint == nil ? 0.5 : 1.2)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if flat {
            content
                .background(RoundedRectangle(cornerRadius: 16).fill(Color(white: 0.13).opacity(0.92)))
                .overlay(edge)
        } else {
            content.modifier(FleetRealGlass(tint: tint, frosted: frosted))
        }
    }
}

private struct FleetRealGlass: ViewModifier {
    let tint: Color?
    let frosted: Bool
    @ViewBuilder
    func body(content: Content) -> some View { content.fleetGlassReal(tint: tint, frosted: frosted) }
}

extension View {
    /// A floating glass panel. `tint` is the identity edge-light (never a fill); `frosted`
    /// clouds the pane for a stuck lane.
    func fleetGlass(tint: Color?, frosted: Bool) -> some View {
        modifier(FleetGlassModifier(tint: tint, frosted: frosted))
    }

    @ViewBuilder
    func fleetGlassReal(tint: Color?, frosted: Bool) -> some View {
        if #available(iOS 26, macOS 26, visionOS 26, *) {
            self.glassEffect(
                frosted ? .regular.interactive() : .regular,
                in: .rect(cornerRadius: 16)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(tint?.opacity(0.55) ?? Color.white.opacity(0.08), lineWidth: tint == nil ? 0.5 : 1.2)
            )
        } else {
            self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(tint?.opacity(0.55) ?? Color.white.opacity(0.08), lineWidth: tint == nil ? 0.5 : 1.2)
                )
        }
    }
}
#endif
