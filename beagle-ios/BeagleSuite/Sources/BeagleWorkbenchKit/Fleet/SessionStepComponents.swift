#if os(iOS) || os(macOS)
import SwiftUI
import BeagleCore

// MARK: - Session turn

struct SessionTurnView: View {
    let turn: SessionTurn
    let number: Int
    let isActive: Bool
    let isSending: Bool
    let onApprove: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: BeagleSpacing.sm) {
            header
            ForEach(turn.steps.filter(\.isRenderable)) { step in
                SessionStepView(step: step, isSending: isSending, onApprove: onApprove)
            }
            footer
        }
    }

    private var header: some View {
        HStack(spacing: BeagleSpacing.xs) {
            Text(turn.prompt == nil ? "antes" : "turno \(number)")
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(BeagleTheme.textTertiary)
            if turn.prompt == nil {
                Text("sessão retomada — o pedido está fora do diário")
                    .font(.system(size: 9))
                    .foregroundStyle(BeagleTheme.textTertiary)
            }
            summaryIcons
            Rectangle().fill(BeagleTheme.hairline).frame(height: 1)
            if isActive {
                Text("em curso")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(BeagleTheme.accent)
            }
        }
        .padding(.top, BeagleSpacing.xs)
    }

    @ViewBuilder
    private var footer: some View {
        if let text = SessionStore.turnFooter(duration: turn.duration(completed: !isActive),
                                              usage: turn.usage) {
            Text(text)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.white.opacity(0.45))
                .padding(.leading, 2)
        }
    }

    @ViewBuilder
    private var summaryIcons: some View {
        let toolCount = turn.steps.filter { if case .tool = $0 { return true }; return false }.count
        HStack(spacing: 5) {
            if toolCount > 0 {
                Label("\(toolCount)", systemImage: "gearshape")
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 9))
                    .foregroundStyle(BeagleTheme.textTertiary)
            }
            if turn.hasDiff {
                Image(systemName: "plus.forwardslash.minus")
                    .font(.system(size: 9))
                    .foregroundStyle(BeagleTheme.truthObserved)
            }
            if turn.requiresApproval {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(BeagleTheme.accent)
            }
        }
    }
}

// MARK: - Timeline step

private struct SessionStepView: View {
    let step: SessionStep
    let isSending: Bool
    let onApprove: (Bool) -> Void

    var body: some View {
        switch step {
        case .prompt(_, let text, _):
            TimelineRail(marker: "▸", color: BeagleTheme.textSecondary) {
                Text(text)
                    .font(.system(.body, weight: .medium))
                    .foregroundStyle(BeagleTheme.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: 720, alignment: .leading)
            }

        case .message(_, let text, _):
            TimelineRail(marker: "●", color: BeagleTheme.accent) {
                Text(text)
                    .font(.system(.body))
                    .foregroundStyle(BeagleTheme.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: 720, alignment: .leading)
            }

        case .tool(_, let name, let detail, _):
            TimelineRail(marker: "⚙", color: BeagleTheme.textTertiary) {
                ToolStepView(name: name, detail: detail)
            }

        case .diff(_, let patch, _):
            TimelineRail(marker: "◆", color: BeagleTheme.truthObserved) { DiffView(patch: patch) }

        case .approval(_, let kind, let detail, let diff, _):
            TimelineRail(marker: "◉", color: BeagleTheme.accent) {
                ApprovalRequestView(kind: kind, detail: detail, diff: diff,
                                    isSending: isSending, onApprove: onApprove)
            }

        case .failure(_, let text, _):
            TimelineRail(marker: "▲", color: BeagleTheme.stateError) {
                Text(text)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(BeagleTheme.stateError)
                    .textSelection(.enabled)
                    .frame(maxWidth: 720, alignment: .leading)
            }

        case .usage:
            EmptyView()
        }
    }
}

private struct ToolStepView: View {
    let name: String
    let detail: String

    var body: some View {
        DisclosureGroup {
            Text(detail)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(BeagleTheme.textTertiary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
        } label: {
            HStack(spacing: BeagleSpacing.xs) {
                Text(name)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(BeagleTheme.textSecondary)
                Text(detail)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(BeagleTheme.textTertiary)
                    .lineLimit(1).truncationMode(.middle)
            }
        }
        .tint(BeagleTheme.textTertiary)
    }
}

struct TimelineRail<Content: View>: View {
    let marker: String
    let color: Color
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .top, spacing: BeagleSpacing.sm) {
            Text(marker)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 14, alignment: .center)
                .padding(.top, 2)
                .accessibilityHidden(true)
            content
            Spacer(minLength: 0)
        }
    }
}

/// Shared unified-diff renderer used by both `SessionView` and `FleetView` (`LaneCard`).
/// Never renders action buttons — `ApprovalRequestView` is the sole approval surface.
struct DiffView: View {
    let patch: String
    private static let autoExpandLineLimit = 24
    @State private var isExpandedOverride: Bool?

    private var isShowingBody: Bool { isExpandedOverride ?? (bodyLines.count <= Self.autoExpandLineLimit) }

    private var files: [String] {
        patch.split(separator: "\n")
            .filter { $0.hasPrefix("+++ b/") }
            .map { String($0.dropFirst(6)) }
    }
    private var additions: Int { lines.filter { $0.hasPrefix("+") && !$0.hasPrefix("+++") }.count }
    private var deletions: Int { lines.filter { $0.hasPrefix("-") && !$0.hasPrefix("---") }.count }
    private var lines: [String] { patch.components(separatedBy: "\n") }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: BeagleSpacing.xs) {
                Text(files.first ?? "mudança proposta")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(BeagleTheme.textSecondary)
                    .lineLimit(1).truncationMode(.head)
                if files.count > 1 {
                    Text("+\(files.count - 1)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(BeagleTheme.textTertiary)
                }
                Text("+\(additions)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Self.addedColor)
                Text("−\(deletions)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Self.removedColor)
                if bodyLines.count > Self.autoExpandLineLimit {
                    Button { isExpandedOverride = !isShowingBody } label: {
                        Text(isShowingBody ? "esconder" : "ver \(bodyLines.count) linhas")
                            .font(.system(size: 9, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(BeagleTheme.accent)
                }
            }

            if isShowingBody {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(bodyLines.enumerated()), id: \.offset) { _, line in
                        Text(line.isEmpty ? " " : line)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Self.lineInk(line))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Self.lineBackground(line))
                    }
                }
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: BeagleRadius.sm).fill(BeagleTheme.surface2))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var bodyLines: [String] {
        lines.filter {
            !$0.hasPrefix("diff --git") && !$0.hasPrefix("index ")
                && !$0.hasPrefix("--- ") && !$0.hasPrefix("+++ ")
                && !$0.hasPrefix("new file mode") && !$0.hasPrefix("deleted file mode")
        }
    }

    private static let addedColor = Color(red: 0.45, green: 0.82, blue: 0.53)
    private static let removedColor = Color(red: 0.95, green: 0.48, blue: 0.48)

    private static func lineInk(_ line: String) -> Color {
        if line.hasPrefix("+") { return addedColor }
        if line.hasPrefix("-") { return removedColor }
        if line.hasPrefix("@@") { return BeagleTheme.textTertiary }
        return BeagleTheme.textSecondary
    }

    private static func lineBackground(_ line: String) -> Color {
        if line.hasPrefix("+") { return addedColor.opacity(0.10) }
        if line.hasPrefix("-") { return removedColor.opacity(0.10) }
        return .clear
    }
}

private struct ApprovalRequestView: View {
    let kind: SessionStep.ApprovalKind
    let detail: String
    let diff: String?
    let isSending: Bool
    let onApprove: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: BeagleSpacing.sm) {
            HStack(spacing: BeagleSpacing.xs) {
                Text("O agente quer \(kind.label)")
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(BeagleTheme.textPrimary)
                Text(kind.reversible ? "reversível por git" : "não se desfaz")
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(BeagleTheme.surface3))
                    .foregroundStyle(kind.reversible ? BeagleTheme.textSecondary : BeagleTheme.stateError)
            }
            if !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(BeagleTheme.textSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(BeagleSpacing.xs)
                    .background(RoundedRectangle(cornerRadius: BeagleRadius.sm).fill(BeagleTheme.surface2))
            }
            if let diff, !diff.isEmpty { DiffView(patch: diff) }
            HStack(spacing: BeagleSpacing.sm) {
                Button { onApprove(true) } label: {
                    Text(kind.reversible ? "Aplicar" : "Rodar")
                        .font(.system(.subheadline, weight: .semibold))
                        .padding(.horizontal, 12).padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .foregroundStyle(BeagleTheme.surface0)
                .background(Capsule().fill(BeagleTheme.accent))
                .keyboardShortcut(.return, modifiers: .command)

                Button { onApprove(false) } label: {
                    Text("Recusar")
                        .font(.system(.subheadline))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .foregroundStyle(BeagleTheme.textSecondary)
                .background(Capsule().stroke(BeagleTheme.hairline))

                if isSending { ProgressView().controlSize(.small) }
            }
            .disabled(isSending)
        }
        .padding(BeagleSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: BeagleRadius.md).fill(BeagleTheme.surface1))
        .overlay(
            RoundedRectangle(cornerRadius: BeagleRadius.md)
                .strokeBorder(BeagleTheme.accent.opacity(0.55), lineWidth: 1.2)
        )
    }
}

struct StreamingCursorView: View {
    @State private var isLit = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(BeagleTheme.accent)
            .frame(width: 7, height: 15)
            .opacity(reduceMotion ? 0.8 : (isLit ? 0.9 : 0.15))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) {
                    isLit = false
                }
            }
            .accessibilityLabel("escrevendo")
    }
}
#endif
