//
//  MessageBubble.swift
//  BeagleCockpit — Companion chat
//
//  A FLAT, opaque, directional message bubble (Messages-style). Per the design system:
//  glass is chrome only — bubbles never use glass. The companion's voice is warm
//  (`companionSurface`/`companionInk`); the user is cool (`userSurface`). Streaming shows
//  a breathing presence dot, not a spinner. Memory grounding shows a provenance chip.
//  See docs/design/2026-06-24-companion-design-system.md (§4 Components).
//

import SwiftUI
import BeagleCore
#if canImport(UIKit)
import UIKit
#endif

struct MessageBubble: View {
    let message: ChatMessage
    /// True only for the last message in the thread — gates "Regenerar" (which re-rolls the
    /// most recent response, so it only makes sense on the latest turn).
    var isLast: Bool = false
    /// Re-roll the last assistant response — provided by the chat screen (calls the store).
    var onRegenerate: (() -> Void)? = nil

    @State private var showThinking = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var activeBubbleSheet: BubbleSheet?
    @State private var goDeepStore = GoDeepStore()

    private enum BubbleSheet: Identifiable {
        case goDeep
        case imagePreview
        var id: String {
            switch self {
            case .goDeep: return "goDeep"
            case .imagePreview: return "imagePreview"
            }
        }
    }

    /// Amber presence accent — the warm ember of the light ancestor.
    static let amberAccent = Color(red: 0.78, green: 0.48, blue: 0.29)

    private var isUser: Bool { message.role == .user }
    /// The text the user actually reads (the companion's note is stripped out) — what we copy,
    /// share, or send to Go-Deeper.
    /// Optional speech output: bubbles also render on screens without audio playback.
    var voiceOutput: CompanionVoice?

    private var displayedText: String { isUser ? message.content : parsed.message }

    var body: some View {
        HStack(spacing: 0) {
            // Text-first (2026-06-28): tighter side margin (md, was xxl) so long
            // Opus replies have room to breathe — user opted for max text width
            // over a "Messages-app" hard side gutter.
            if isUser { Spacer(minLength: BeagleSpacing.md) }

            VStack(alignment: isUser ? .trailing : .leading, spacing: BeagleSpacing.xxs) {
                bubble
                    .contextMenu { if !isThinking { messageActions } }
                    .sheet(item: $activeBubbleSheet) { sheet in
                        switch sheet {
                        case .goDeep:
                            GoDeepView(store: goDeepStore, prompt: displayedText)
                        case .imagePreview:
                            if let data = message.imageData {
                                ChatImageLightboxView(imageData: data)
                            }
                        }
                    }
                if !isUser, let thinking = parsed.thinking {
                    thinkingDisclosure(thinking)
                }
                if !isUser, !isThinking, !message.isProvisional {
                    let provenance = groundingLabel
                    let showVoiceButton = voiceOutput != nil && (
                        isLast
                        || (voiceOutput?.isSpeaking(message.id.uuidString) == true)
                        || (voiceOutput?.isFetching(message.id.uuidString) == true)
                    )
                    let floorReason = LocalFloor.reason(fromSource: message.source)
                    if provenance != nil || showVoiceButton || floorReason != nil {
                        // At accessibility sizes the row stacks: side by side, the reason got
                        // squeezed into a ~97pt column and hyphenated mid-word.
                        let footerLayout = dynamicTypeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: BeagleSpacing.xxs))
                            : AnyLayout(HStackLayout(spacing: BeagleSpacing.xs))
                        footerLayout {
                            if let floorReason {
                                // The floor phrase stays his voice; this says, outside it, that
                                // the turn failed and offers the way back.
                                FloorFailureChip(
                                    reason: floorReason,
                                    onRetry: isLast ? onRegenerate : nil
                                )
                            } else if let provenance {
                                MemoryProvenanceChip(label: provenance)
                            }
                            if showVoiceButton, let voiceOutput {
                                listenButton(voiceOutput)
                            }
                        }
                    }
                }
            }

            if !isUser { Spacer(minLength: BeagleSpacing.md) }
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    // Long-press actions on a bubble — the native chat pattern (Claude/ChatGPT/Messages all use
    // a context menu here, not swipe, which fights the scroll). The Go-Deeper sheet is presented
    // from bubble state (not inside the menu) to dodge the context-menu→sheet teardown bug.
    @ViewBuilder
    private var messageActions: some View {
        Button { copyText() } label: { Label("Copiar texto", systemImage: "doc.on.doc") }
        if message.imageData != nil {
            Button { activeBubbleSheet = .imagePreview } label: {
                Label("Ampliar imagem", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            #if canImport(UIKit)
            Button {
                if let data = message.imageData, let img = UIImage(data: data) {
                    UIPasteboard.general.image = img
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
            } label: {
                Label("Copiar imagem", systemImage: "photo.on.rectangle")
            }
            #endif
        }
        Button { activeBubbleSheet = .goDeep } label: { Label("Go Deeper", systemImage: "scope") }
        if !isUser, let voiceOutput {
            let id = message.id.uuidString
            let isActive = voiceOutput.isSpeaking(id) || voiceOutput.isFetching(id)
            Button {
                Task {
                    if isActive { voiceOutput.stop() }
                    else { await voiceOutput.speak(parsed.message, id: id) }
                }
            } label: {
                Label(
                    isActive ? "Parar leitura em voz" : "Ouvir resposta",
                    systemImage: isActive ? "stop.fill" : "speaker.wave.2"
                )
            }
        }
        if !isUser, isLast, let onRegenerate {
            Button { onRegenerate() } label: { Label("Regenerar", systemImage: "arrow.clockwise") }
        }
        ShareLink(item: displayedText) { Label("Compartilhar", systemImage: "square.and.arrow.up") }
    }

    private func copyText() {
        #if canImport(UIKit)
        UIPasteboard.general.string = displayedText
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }

    /// Split the companion's internal note (presence framing + "Nota rápida" reasoning)
    /// from the warm message it actually says. The model puts the note above a `---` rule.
    private var parsed: (message: String, thinking: String?) {
        let c = message.content
        guard let r = c.range(of: "\n---\n") ?? c.range(of: "\n---") else { return (c, nil) }
        let before = c[..<r.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        let after = c[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        let looksLikeNote = ["nota", "pergunta viva", "interpretação", "próximo movimento", "abana"]
            .contains { before.range(of: $0, options: .caseInsensitive) != nil }
        return (after.isEmpty || !looksLikeNote) ? (c, nil) : (after, before)
    }

    @ViewBuilder
    private func thinkingDisclosure(_ thinking: String) -> some View {
        VStack(alignment: .leading, spacing: BeagleSpacing.xs) {
            Button {
                withAnimation(.snappy(duration: 0.25)) { showThinking.toggle() }
            } label: {
                HStack(spacing: BeagleSpacing.xxs) {
                    Image(systemName: showThinking ? "chevron.down" : "chevron.right")
                        .font(BeagleFont.caption2.font.weight(.semibold))
                    Text(showThinking ? "esconder o que penso" : "ver o que penso")
                        .font(BeagleFont.caption2.font)
                }
                .foregroundStyle(BeagleTheme.textTertiary)
            }
            .buttonStyle(.plain)

            if showThinking {
                Text(thinking)
                    .font(BeagleFont.footnote.font)
                    .foregroundStyle(BeagleTheme.textSecondary)
                    .textSelection(.enabled)
                    .padding(BeagleSpacing.sm)
                    .background(BeagleTheme.companionSurface.opacity(0.5), in: RoundedRectangle(cornerRadius: BeagleRadius.md))
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.leading, BeagleSpacing.xs)
    }

    // MARK: - Bubble

    /// Companion is thinking — request in flight, no text yet.
    /// Ouvir a última fala dele.
    ///
    /// Só na ÚLTIMA e só dele: um botão em cada bolha viraria enfeite, e ouvir
    /// uma resposta de três turnos atrás não é um gesto que alguém faz.
    @ViewBuilder
    private func listenButton(_ voiceOutput: CompanionVoice) -> some View {
        let isSpeaking = voiceOutput.isSpeaking(message.id.uuidString)
        Button {
            Task {
                if isSpeaking { voiceOutput.stop() }
                else { await voiceOutput.speak(parsed.message, id: message.id.uuidString) }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isSpeaking ? "stop.fill" : "speaker.wave.2")
                    .font(BeagleFont.caption.font.weight(.medium))
                Text(isSpeaking ? "parar" : "ouvir")
                    .font(BeagleFont.caption.font)
            }
            // Secondary, not tertiary: tertiary over the dark aurora fell below legible contrast.
            .foregroundStyle(isSpeaking ? Self.amberAccent : BeagleTheme.textSecondary)
            .padding(.horizontal, 9)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(voiceOutput.isFetching)
        .opacity(voiceOutput.isFetching && !isSpeaking ? 0.45 : 1)
        .accessibilityLabel(isSpeaking ? "Parar de ouvir" : "Ouvir esta resposta")
    }

    private var isThinking: Bool { !isUser && message.isStreaming && message.content.isEmpty }

    private var bubble: some View {
        Group {
            if isThinking {
                TypingIndicator()
                    .padding(.vertical, 14)
                    .padding(.horizontal, BeagleSpacing.md)
            } else if isUser {
                // Você sabe o que escreveu. A tela serve à voz dele.
                VStack(alignment: .trailing, spacing: BeagleSpacing.xs) {
                    if let data = message.imageData {
                        userAttachedImageView(data)
                    }
                    let caption = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
                    let showCaption = !caption.isEmpty && !(message.imageData != nil && caption == "Olha esta imagem comigo.")
                    if showCaption {
                        // Still quieter than his serif voice, but legible: upright and 0.72
                        // (0.58 italic washed out over the aurora).
                        Text(message.content)
                            .font(BeagleFont.body.font)
                            .foregroundStyle(BeagleTheme.textPrimary.opacity(0.72))
                            .multilineTextAlignment(.trailing)
                            .textSelection(.enabled)
                    }
                }
                .padding(.vertical, BeagleSpacing.sm)
                .padding(.horizontal, BeagleSpacing.md)
            } else if message.isProvisional {
                // Instant on-device presence — warm pt-BR opener, styled as a soft murmur (not a
                // final answer) until the grounded cloud reply replaces it.
                Text(message.content)
                    .font(BeagleFont.body.font.italic())
                    .foregroundStyle(BeagleTheme.companionInk.opacity(0.6))
                    .padding(.vertical, BeagleSpacing.sm)
                    .padding(.horizontal, BeagleSpacing.md)
            } else {
                // Companion replies render real markdown — code blocks (with copy), lists,
                // tables, headings, emphasis — instead of a flat string.
                MarkdownText(
                    text: parsed.message,
                    inkColor: BeagleTheme.companionInk,
                    bodyFont: .system(.body, design: .serif),
                    headingDesign: .serif,
                    lineSpacingPt: 6.5
                )
                .padding(.vertical, BeagleSpacing.sm)
                .padding(.leading, BeagleSpacing.md)
                .padding(.trailing, BeagleSpacing.sm)
            }
        }
        // Bolhas simétricas tratavam as duas falas como a mesma coisa. Não são:
        // a sua é telegráfica, a dele é parágrafo. Moldura de altura inteira
        // vira caixa; uma marca curta no início do turno é assinatura.
        .overlay(alignment: .topLeading) {
            if !isUser && !isThinking {
                Capsule()
                    .fill(Self.amberAccent)
                    .frame(width: 2.5, height: 20)
                    .padding(.top, BeagleSpacing.sm + 3)
                    .padding(.leading, 3)
            }
        }
        .frame(maxWidth: 620, alignment: isUser ? .trailing : .leading)
    }

    private var bubbleShape: UnevenRoundedRectangle {
        let r = BeagleRadius.lg
        let tail: CGFloat = 4
        return UnevenRoundedRectangle(
            topLeadingRadius: r,
            bottomLeadingRadius: isUser ? r : tail,
            bottomTrailingRadius: isUser ? tail : r,
            topTrailingRadius: r
        )
    }

    @ViewBuilder
    private func userAttachedImageView(_ data: Data) -> some View {
        #if canImport(UIKit)
        if let uiImage = UIImage(data: data) {
            Button {
                activeBubbleSheet = .imagePreview
            } label: {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 260, maxHeight: 300)
                    .clipShape(RoundedRectangle(cornerRadius: BeagleRadius.md, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: BeagleRadius.md, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Imagem enviada — toque para ampliar")
        }
        #elseif canImport(AppKit)
        if let nsImage = NSImage(data: data) {
            Image(nsImage: nsImage)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 260, maxHeight: 300)
                .clipShape(RoundedRectangle(cornerRadius: BeagleRadius.md, style: .continuous))
        }
        #endif
    }

    /// Quiet provenance when the companion grounded on memory/physiome/MoE/MCP/Vision/iPhone tools (finding 7).
    private var groundingLabel: String? {
        let visionPrefix = message.hadVisualContext ? "visão · " : ""
        let badges = AppleDeviceToolsBridge.provenanceBadges(for: message.executedTools)
        let toolsPrefix = badges.isEmpty ? "" : badges.joined(separator: " + ") + " · "

        if let source = message.source, !source.isEmpty {
            switch source {
            case "physiome", "physiome-digest": return visionPrefix + toolsPrefix + "do teu corpo"
            case "exocortex", "memory", "recall": return visionPrefix + toolsPrefix + "do que lembro de ti"
            case "beagle-moe-mcp":
                return message.savedToMemory
                    ? visionPrefix + toolsPrefix + "MoE · sem censura + MCP · salvo na memória"
                    : visionPrefix + toolsPrefix + "MoE · sem censura + MCP"
            case "beagle-direct-mcp":
                let m = message.model ?? "GPT"
                return message.savedToMemory
                    ? visionPrefix + toolsPrefix + "\(m) · MCP · salvo na memória"
                    : visionPrefix + toolsPrefix + "\(m) · MCP"
            case "cloud-stream":
                if message.savedToMemory {
                    return visionPrefix + toolsPrefix + "salvo na memória do cluster"
                }
                if !badges.isEmpty {
                    return visionPrefix + badges.joined(separator: " + ")
                }
                return message.hadVisualContext ? "visão multimodal · cluster" : nil
            default: break
            }
        }
        if message.isLocal {
            return message.savedToMemory
                ? visionPrefix + toolsPrefix + "local sem censura · salvo na memória"
                : visionPrefix + toolsPrefix + "local sem censura · on-device"
        }
        if message.savedToMemory {
            return visionPrefix + toolsPrefix + "salvo na memória do cluster"
        }
        if !badges.isEmpty {
            return visionPrefix + badges.joined(separator: " + ")
        }
        if message.hadVisualContext {
            return "visão multimodal"
        }
        return nil
    }
}

private struct ChatImageLightboxView: View {
    let imageData: Data
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1.0

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                #if canImport(UIKit)
                if let uiImage = UIImage(data: imageData) {
                    ScrollView([.horizontal, .vertical], showsIndicators: false) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFit()
                            .scaleEffect(scale)
                            .gesture(
                                MagnificationGesture()
                                    .onChanged { value in
                                        scale = min(max(value, 1.0), 4.0)
                                    }
                            )
                            .onTapGesture(count: 2) {
                                withAnimation(.snappy(duration: 0.22)) {
                                    scale = scale > 1.1 ? 1.0 : 2.2
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding()
                    }
                }
                #endif
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fechar") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
            #if os(iOS)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            #endif
        }
    }
}

// MARK: - Streaming presence (breathing dot, not a spinner)

private struct TypingIndicator: View {
    @State private var animate = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(BeagleTheme.companionInk.opacity(0.75))
                    .frame(width: 7, height: 7)
                    .scaleEffect(animate ? 1.0 : 0.5)
                    .opacity(animate ? 1.0 : 0.4)
                    .animation(
                        reduceMotion ? nil :
                            .easeInOut(duration: 0.6).repeatForever().delay(Double(i) * 0.18),
                        value: animate)
            }
        }
        .onAppear { animate = true }
        .accessibilityLabel("pensando")
    }
}

// MARK: - Floor failure chip

/// Shown under a turn that fell to `LocalFloor`: names what failed and, on the last
/// turn, offers "tentar de novo". Neutral colors on purpose — it reports, it doesn't alarm.
private struct FloorFailureChip: View {
    let reason: LocalFloor.Reason
    let onRetry: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Accessibility sizes stack reason over retry so neither gets squeezed into a narrow
        // column (that wrapped "tentar / de / novo" and hyphenated the reason mid-word).
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: BeagleSpacing.xxs))
        layout {
            HStack(alignment: .firstTextBaseline, spacing: BeagleSpacing.xxs) {
                Image(systemName: reason == .offline ? "wifi.slash" : "exclamationmark.circle")
                    .font(BeagleFont.caption.font.weight(.semibold))
                Text(LocalFloor.label(reason))
                    .font(BeagleFont.caption.font)
            }
            if let onRetry {
                if !stacked {
                    Text("·").font(BeagleFont.caption.font)
                }
                Button(action: onRetry) {
                    Text("tentar de novo")
                        .font(BeagleFont.caption.font.weight(.semibold))
                        .foregroundStyle(BeagleTheme.truthObserved)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("chat.message.floorRetryButton")
            }
        }
        .foregroundStyle(BeagleTheme.textSecondary)
        .padding(.leading, BeagleSpacing.xs)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Resposta não chegou: \(LocalFloor.label(reason))")
    }
}

// MARK: - Memory provenance chip

private struct MemoryProvenanceChip: View {
    let label: String

    var body: some View {
        HStack(spacing: BeagleSpacing.xxs) {
            Image(systemName: "sparkle")
                .font(BeagleFont.caption2.font.weight(.semibold))
            Text(label)
                .font(BeagleFont.caption2.font)
        }
        .foregroundStyle(BeagleTheme.memoryGrounded)
        .padding(.horizontal, BeagleSpacing.xs)
        .padding(.vertical, 2)
        .background(BeagleTheme.memoryGrounded.opacity(0.12), in: Capsule())
        .padding(.leading, BeagleSpacing.xs)
    }
}
