//
//  ChatScreen+Conversation.swift
//  BeagleCockpit — Companion chat chrome, ambient layers, conversation feed & empty state
//

import SwiftUI
import BeagleCore
#if canImport(UIKit)
import UIKit
#endif

extension ChatScreen {

    // MARK: - Top bar

    // Minimal top bar: history (☰) · conversation title · new (＋). Liquid Glass buttons that
    // float over the aurora. NO GlassEffectContainer/glassEffectID — those try to MORPH the glass
    // when state changes (e.g. presenting the drawer), which made the buttons flicker / lose their
    // effect on tap. Plain per-button glass is stable.
    var topBar: some View {
        HStack(spacing: BeagleSpacing.xs) {
            topBarButton(
                "line.3.horizontal",
                accessibilityLabel: "Histórico e menu",
                accessibilityIdentifier: "chat.topBar.drawerButton"
            ) { activeSheet = .history }
            Spacer(minLength: 0)
            // The avatar is the door to him: Presença (signals, memory, tools). Always shown,
            // even on the empty greeting, because the tools no longer live in the drawer.
            Button {
                #if canImport(UIKit)
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                #endif
                onOpenPresence?()
            } label: {
                companionPortrait
                    .frame(width: 32, height: 32)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(onOpenPresence == nil)
            .accessibilityLabel("Presença do Beagle")
            .accessibilityHint("Sinais, memória e ferramentas")
            .accessibilityIdentifier("chat.topBar.presenceButton")
            VStack(spacing: 2) {
                Text(store.currentConversationTitle)
                    .font(BeagleFont.subheadline.font.weight(.semibold))
                    .foregroundStyle(BeagleTheme.companionInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityIdentifier("chat.topBar.title")
                    // Legibility over the variable aurora - a soft dark halo keeps the title
                    // readable whether it floats over bright green or deep night.
                    .shadow(color: .black.opacity(0.45), radius: 4, y: 0.5)
                // The Agora block distilled to three words: day-part, hour, readiness (when
                // HealthKit has a signal). Same vocabulary the server puts in the model
                // own Agora block - never invents a state the model was not given.
                Text(agoraStrip)
                    .font(BeagleFont.caption2.font)
                    .foregroundStyle(BeagleTheme.textSecondary)
                    .shadow(color: .black.opacity(0.45), radius: 4, y: 0.5)
            }
            // Bar text grows with Dynamic Type but stops at AX1, like system navigation bars:
            // beyond that the title collapsed to "Acor…" and the bar ate a quarter of the screen.
            // The transcript itself keeps scaling fully.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            Spacer(minLength: 0)
            voiceTopBarControl
            topBarButton(
                "square.and.pencil",
                accessibilityLabel: "Nova conversa",
                accessibilityIdentifier: "chat.topBar.newChatButton"
            ) {
                voiceOutput.stop()
                withAnimation(.easeOut(duration: 0.25)) { store.newConversation() }
            }
        }
        .padding(.horizontal, BeagleSpacing.md)
        .padding(.top, BeagleSpacing.sm)
        // Always reachable: the bar no longer melts away on scroll (that left ☰/novo out of
        // reach and the transcript hard-clipped under an empty band).
        .padding(.bottom, BeagleSpacing.sm)
    }

    private func topBarButton(
        _ system: String,
        accessibilityLabel: String,
        accessibilityIdentifier: String,
        action: @escaping () -> Void
    ) -> some View {
        // NO `.glassEffect` on these buttons: on iOS 26/27 glass applied to a Button mismatches the
        // tap region (the glass shape ≠ the hittable area), so taps were silently lost — that's why
        // the ☰ "didn't open" the drawer while the composer Menu (not a glass button) worked. A
        // frosted-material circle + an explicit `.contentShape(Circle())` makes the WHOLE circle a
        // reliable tap target.
        Button {
            #if canImport(UIKit)
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            #endif
            action()
        } label: {
            Image(systemName: system)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(BeagleTheme.companionInk.opacity(0.9))
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    // MARK: - Presence & ambient layers

    // Ambient light stays behind the text; the companion has its own space.
    var presenceBackground: some View {
        AuroraPresence(
            breath: breath,
            weather: weather,
            isStreaming: store.isStreaming,
            size: store.messages.isEmpty ? .greeter : .header
        )
        .opacity(store.messages.isEmpty ? 0.32 : 0.10)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: store.messages.isEmpty)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var companionPortrait: some View {
        PrimordialPresence(
            state: presenceState,
            breath: breath,
            sky: weather?.band ?? .calm
        )
        .accessibilityHidden(true)
    }

    // Top-right "novo" button — clears the conversation thread. Floats over the
    // chat so it doesn't steal layout space. Glass capsule + hairline.
    private var newConversationButton: some View {
        VStack {
            HStack {
                Spacer()
                Button {
                    #if canImport(UIKit)
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                    #endif
                    withAnimation(.easeOut(duration: 0.25)) { store.clear() }
                } label: {
                    Label("novo", systemImage: "square.and.pencil")
                        .font(BeagleFont.caption.font.weight(.medium))
                        .foregroundStyle(BeagleTheme.companionInk.opacity(0.85))
                        .padding(.horizontal, BeagleSpacing.sm)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))
                .padding(.trailing, BeagleSpacing.md)
                .padding(.top, BeagleSpacing.sm)
            }
            Spacer()
        }
    }

    // Live body strip — HRV / breath / wrist temp / sleep — pulled from PhysioStore.
    // Renders only when at least one signal is available; chips collapse otherwise.
    @ViewBuilder
    private var bodyStrip: some View {
        if let p = posture, hasAnyBodySignal(p) {
            HStack(spacing: BeagleSpacing.sm) {
                if let h = p.hrv { bodyChip("\(Int(h)) ms", system: "waveform.path.ecg") }
                if let r = p.respiratoryRate { bodyChip("\(Int(r.rounded())) bpm", system: "wind") }
                if let s = p.sleepQuality { bodyChip("\(Int((s * 100).rounded()))% sono", system: "moon.zzz") }
                if let t = p.wristTemperature {
                    let sign = t >= 0 ? "+" : ""
                    bodyChip("\(sign)\(String(format: "%.1f", t))°", system: "thermometer.medium")
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, BeagleSpacing.md)
        }
    }

    private func hasAnyBodySignal(_ p: CognitivePosture) -> Bool {
        p.hrv != nil || p.respiratoryRate != nil || p.sleepQuality != nil || p.wristTemperature != nil
    }

    private func bodyChip(_ text: String, system: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: system)
                .font(BeagleFont.caption2.font.weight(.medium))
            Text(text)
                .font(BeagleFont.caption2.font.weight(.medium))
        }
        .foregroundStyle(BeagleTheme.companionInk.opacity(0.75))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .glassEffect(.regular, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5))
    }

    // Aurora glow rising from the composer — geomagnetic dawn.
    var hearth: some View {
        let kp = weather?.kp ?? 1.0
        let stormBoost = min(0.25, max(0, (kp - 2) / 20))
        return RadialGradient(
            colors: [
                BeagleTheme.auroraGreen.opacity(0.18 + stormBoost),
                BeagleTheme.auroraTeal.opacity(0.14 + stormBoost),
                BeagleTheme.auroraViolet.opacity(0.10 + stormBoost),
                BeagleTheme.auroraNight.opacity(0.55),
                .clear
            ],
            center: UnitPoint(x: 0.5, y: 0.95),
            startRadius: 0,
            endRadius: 520
        )
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: - Conversation (flat content above the mesh)

    /// A CHEGADA — item 7 do desenho: "quando há material, ao abrir o app ele já
    /// disse algo".
    ///
    /// Visualmente distinta da carta de propósito. A fala em resposta tem serifa e
    /// a marca âmbar no início do turno; isto é um bloco recuado, com filete e uma
    /// etiqueta que diz QUANDO foi dito. A diferença não é decorativa: sem ela,
    /// algo escrito antes dele chegar leria como resposta ao que ele acabou de
    /// dizer — e ele confiaria numa réplica que nunca houve.
    @ViewBuilder
    private var arrivalBanner: some View {
        if arrival.hasContent {
            VStack(alignment: .leading, spacing: BeagleSpacing.xs) {
                HStack(spacing: BeagleSpacing.xxs) {
                    Text("ENQUANTO VOCÊ NÃO ESTAVA")
                        .font(BeagleFont.caption2.font.weight(.semibold))
                        .tracking(1.1)
                        .foregroundStyle(MessageBubble.amberAccent.opacity(0.85))
                    Spacer(minLength: 0)
                    Button {
                        withAnimation(BeagleMotion.snappy) { arrival.dismiss() }
                    } label: {
                        Image(systemName: "xmark")
                            .font(BeagleFont.caption.font.weight(.semibold))
                            .foregroundStyle(BeagleTheme.textSecondary)
                            // 44pt hit area (HIG minimum); the glyph stays small.
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, -BeagleSpacing.sm)   // don't let the hit area inflate the row
                    .accessibilityLabel("Dispensar")
                }
                // Compact by design: three lines of the Elevator. The full synthesis (~11k
                // chars) opens in its own sheet instead of expanding inside the chat, where it
                // used to push the conversation four screens down.
                Button {
                    activeSheet = .arrival
                } label: {
                    Text(Self.inlineMarkdown(arrival.summaryText))
                        .font(.system(.callout, design: .serif))
                        .foregroundStyle(BeagleTheme.companionInk.opacity(0.92))
                        .lineSpacing(4)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Abre a síntese completa")

                if let nextMove = arrival.nextMove {
                    Button {
                        // Hands the move to the composer — never sends on his behalf.
                        draft = "Vamos ao próximo movimento: \(nextMove)"
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: BeagleSpacing.xxs) {
                            Image(systemName: "arrow.right")
                                .font(BeagleFont.footnote.font.weight(.semibold))
                            Text(nextMove)
                                .font(BeagleFont.footnote.font.weight(.medium))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .foregroundStyle(BeagleTheme.truthObserved)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Próximo movimento: \(nextMove)")
                    .accessibilityHint("Coloca no campo de mensagem, sem enviar")
                }

                // Always offered: the line above is cut at three lines, so even the Elevator
                // alone can have more to read.
                if !arrival.fullText.isEmpty {
                    Button {
                        activeSheet = .arrival
                    } label: {
                        Text("ler tudo")
                            .font(BeagleFont.footnote.font.weight(.medium))
                            .foregroundStyle(MessageBubble.amberAccent.opacity(0.9))
                            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("chat.arrival.readAllButton")
                }
            }
            .padding(.leading, BeagleSpacing.sm)
            .padding(.trailing, BeagleSpacing.xs)
            .padding(.vertical, BeagleSpacing.sm)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(MessageBubble.amberAccent.opacity(0.5))
                    .frame(width: 2)
            }
            .frame(maxWidth: 620, alignment: .leading)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    /// Inline emphasis (bold/italic/links) for the compact arrival line; block syntax is
    /// already stripped by `ArrivalStore.extractElevatorSection`. Falls back to the raw text.
    static func inlineMarkdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    var conversation: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    LazyVStack(spacing: BeagleSpacing.lg) {
                        arrivalBanner
                        ForEach(store.messages) { message in
                            MessageBubble(
                                message: message,
                                isLast: message.id == store.messages.last?.id,
                                onRegenerate: { Task { await store.regenerateLastResponse() } },
                                voiceOutput: voiceOutput
                            )
                            .id(message.id)
                        }
                        // Presence LAYER — a murmur about the wait, not a line of his letter.
                        // Lives outside the message list so server-authored text never renders
                        // in serif as his voice (desenho 2026-08-02, item 5).
                        if (store.isStreaming || gptLive.activeDelegationCount > 0),
                           let note = store.presenceNote,
                           !note.isEmpty {
                            Text(note)
                                .font(BeagleFont.footnote.font.italic())
                                .foregroundStyle(BeagleTheme.textTertiary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, BeagleSpacing.xs)
                                .transition(.opacity)
                        }
                        // The safe-area inset reserves the composer; this is only breathing room.
                        Color.clear.frame(height: BeagleSpacing.sm).id(Self.bottomAnchor)
                    }
                    .padding(.horizontal, BeagleSpacing.md)
                    .padding(.top, BeagleSpacing.md)
                    .frame(maxWidth: 760, alignment: .bottom)
                    .frame(maxWidth: .infinity, alignment: .bottom)
                    .animation(.easeOut(duration: 0.25), value: store.messages.count)
                }
                .defaultScrollAnchor(.bottom)   // recent messages hug the composer; void goes up top
                .scrollDismissesKeyboard(.interactively)
                // Top: hard (frosted) edge — with .soft, large serif text bled through and collided
                // with the bar subtitle. Bottom: soft fade into the composer.
                .scrollEdgeEffectStyle(.hard, for: .top)
                .scrollEdgeEffectStyle(.soft, for: .bottom)
                // Smart tail proximity tracking (R3).
                .onScrollGeometryChange(for: ConversationScrollPolicy.Metrics.self) { geo in
                    let isScrollable = geo.contentSize.height > geo.containerSize.height + 24
                    let distance = ConversationScrollPolicy.distanceFromBottom(
                        contentHeight: geo.contentSize.height,
                        contentOffsetY: geo.contentOffset.y,
                        containerHeight: geo.containerSize.height,
                        bottomInset: geo.contentInsets.bottom
                    )
                    return ConversationScrollPolicy.Metrics(
                        offsetY: geo.contentOffset.y + geo.contentInsets.top,
                        containerHeight: geo.containerSize.height,
                        contentHeight: geo.contentSize.height,
                        distanceFromBottom: distance,
                        isScrollable: isScrollable
                    )
                } action: { oldMetrics, newMetrics in
                    scrollFollowState = ConversationScrollPolicy.updatedFollowState(
                        current: scrollFollowState,
                        oldMetrics: oldMetrics,
                        newMetrics: newMetrics
                    )
                }
                .onChange(of: store.messages.last?.content) { _, _ in
                    let isUser = store.messages.last?.role == .user
                    let decision = ConversationScrollPolicy.nextStateOnIncomingUpdate(
                        state: scrollFollowState,
                        isUserMessage: isUser
                    )
                    scrollFollowState = decision.nextState
                    if decision.shouldScroll {
                        proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
                    }
                }
                .onChange(of: store.messages.count) { _, _ in
                    let isUser = store.messages.last?.role == .user
                    let decision = ConversationScrollPolicy.nextStateOnIncomingUpdate(
                        state: scrollFollowState,
                        isUserMessage: isUser
                    )
                    scrollFollowState = decision.nextState
                    if decision.shouldScroll {
                        withAnimation(.snappy(duration: 0.22)) {
                            proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
                        }
                    }
                }

                if !scrollFollowState.isNearBottom {
                    scrollToBottomButton(hasUnread: scrollFollowState.hasUnreadBelow || store.isStreaming) {
                        scrollFollowState = ConversationScrollPolicy.resetForBottomJump()
                        withAnimation(.snappy(duration: 0.25)) {
                            proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
                        }
                    }
                    .padding(.trailing, BeagleSpacing.md)
                    .padding(.bottom, BeagleSpacing.sm)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: scrollFollowState.isNearBottom)
        }
    }
    private func scrollToBottomButton(hasUnread: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down")
                    .font(.system(size: 12, weight: .semibold))
                if hasUnread {
                    Text("Nova resposta")
                        .font(BeagleFont.caption.font.weight(.medium))
                }
            }
            .foregroundStyle(BeagleTheme.companionInk.opacity(0.95))
            .padding(.horizontal, hasUnread ? 12 : 10)
            .padding(.vertical, 9)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hasUnread ? "Ir para a nova resposta" : "Ir para o final da conversa")
        .accessibilityIdentifier("chat.scrollToBottomButton")
    }

    // MARK: - Composer (the only glass)

    var composer: some View {
        ChatComposer(
            text: $draft,
            depth: $depth,
            attachedImageData: $attachedImageData,
            attachedDocument: $attachedDocument,
            isStreaming: store.isStreaming,
            onSend: send,
            voice: voice,
            // Só o turno FALADO carrega tom. Digitado envia nil, e nil significa
            // "não falei" — não "falei normal".
            onVoiceCommit: { spoken in
                handleVoiceCommittedUtterance(spoken)
            },
            onWillArmVoice: {
                voiceOutput.stop()
            },
            onRequestCamera: {
                #if os(iOS)
                activeSheet = .camera
                #endif
            },
            onRequestScanner: {
                #if os(iOS)
                activeSheet = .documentScanner
                #endif
            }
        )
        .padding(.horizontal, BeagleSpacing.md)
        .padding(.bottom, BeagleSpacing.sm)
        .shadow(color: .black.opacity(0.35), radius: 18, y: 6)   // lift off the surface
    }

    // MARK: - Empty state (warm, zero-friction — no forms)

    var greeting: some View {
        let story = BodyStory.opening(physioSnapshot, hour: Calendar.current.component(.hour, from: Date()))
        return VStack(spacing: BeagleSpacing.lg) {
            companionPortrait
                .frame(width: 200, height: 170)
                .clipShape(RoundedRectangle(cornerRadius: 48))

            VStack(spacing: BeagleSpacing.sm) {
                Text(story.line)
                    .font(.system(.title2, design: .serif).weight(.medium))
                    .foregroundStyle(BeagleTheme.companionInk)
                    .accessibilityAddTraits(.isHeader)
                Text(story.follow)
                    .font(BeagleFont.callout.font)
                    .foregroundStyle(BeagleTheme.textSecondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)

            resumeConversation
            quickLaunchCapsules
        }
        .padding(.horizontal, BeagleSpacing.lg)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("chat.welcome")
    }

    @ViewBuilder
    private var resumeConversation: some View {
        // History is pinned-first; resuming must use recency instead of pin order.
        if let recent = store.conversations()
            .filter({ $0.id != store.currentConversationId && !($0.title ?? "").isEmpty })
            .max(by: { $0.updatedAt < $1.updatedAt }) {
            Button {
                voiceOutput.stop()
                store.switchTo(conversationId: recent.id)
            } label: {
                HStack(spacing: BeagleSpacing.sm) {
                    Image(systemName: "arrow.uturn.backward")
                        .foregroundStyle(BeagleTheme.auroraTeal)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Retomar conversa")
                            .font(.caption)
                            .foregroundStyle(BeagleTheme.textSecondary)
                        Text(recent.displayTitle)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(BeagleTheme.companionInk)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BeagleTheme.textSecondary)
                }
                .padding(BeagleSpacing.md)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(BeagleTheme.companionInk.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
                .contentShape(RoundedRectangle(cornerRadius: 18))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("chat.welcome.resumeButton")
        }
    }

    private var quickLaunchCapsules: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: BeagleSpacing.sm)], spacing: BeagleSpacing.sm) {
            if let onOpenDailySynthesis {
                quickLaunchChip(
                    title: DailyBriefingBuilder.cachedTodaySynthesis() != nil ? "Síntese pronta" : "Síntese matinal",
                    systemImage: "sun.horizon.fill",
                    tint: BeagleTheme.postureWarm,
                    action: onOpenDailySynthesis
                )
            }
            if let onOpenDeepExploration {
                quickLaunchChip(
                    title: "Explorar uma ideia",
                    systemImage: "scope",
                    tint: BeagleTheme.truthRemembered,
                    action: onOpenDeepExploration
                )
            }
            quickLaunchChip(
                title: liveVoice.isActive ? "Encerrar voz" : "Conversar por voz",
                systemImage: "waveform",
                tint: BeagleTheme.truthObserved
            ) {
                Task {
                    if liveVoice.isActive {
                        endLiveVoiceSession()
                    } else {
                        await startLiveVoiceSession()
                    }
                }
            }
        }
    }

    private func quickLaunchChip(
        title: String,
        systemImage: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            #if canImport(UIKit)
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            #endif
            action()
        } label: {
            HStack(spacing: BeagleSpacing.xs) {
                Image(systemName: systemImage)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(title)
                    .foregroundStyle(BeagleTheme.companionInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, BeagleSpacing.sm)
            .padding(.vertical, BeagleSpacing.xs)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(BeagleTheme.companionInk.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(tint.opacity(0.20), lineWidth: 0.5))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Agora strip (top bar)

    /// Day-part word for the top bar. Same hour buckets as BodyStory.salutation so the
    /// greeting and the strip never disagree about what time of day it is.
    private var periodWord: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12:  return "manhã"
        case 12..<18: return "tarde"
        case 18..<24: return "noite"
        default:      return "madrugada"
        }
    }

    private var hourString: String {
        "\(Calendar.current.component(.hour, from: Date()))h"
    }

    /// Same readiness word the server puts in the model's ## Agora block
    /// (temporal-context.mjs readinessPtBR) — derived from store.physioSummary, NOT
    /// posture, so the strip never contradicts what the model was just told. nil when
    /// there's no HealthKit signal to derive it from (never invents a state).
    private var stateWord: String? {
        switch store.physioSummary?.readiness {
        case .restored: return "recuperado"
        case .steady: return "estável"
        case .strained: return "tenso"
        case .unavailable, .none: return nil
        }
    }

    private var agoraStrip: String {
        var parts = [periodWord, hourString]
        if let stateWord { parts.append(stateWord) }
        return parts.joined(separator: " · ")
    }

    /// Body-as-story snapshot. Reads the wired store (flow ← HRV); `--demo` injects a
    /// realistic body state so the attuned greeting renders without live HealthKit (sim).
    private var physioSnapshot: PhysioSnapshot {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--demo") || args.contains("--demo-chat") {
            return PhysioSnapshot(sleepQuality: "light", flow: "STRESS", restingHRElevated: true)
        }
        // Real sleep quality (deep+REM ratio) → narrative word, never a number.
        let sleep: String? = store.sleepQuality01.map { q in
            q < 0.35 ? "light" : (q > 0.65 ? "deep" : "ok")
        }.flatMap { $0 == "ok" ? nil : $0 }
        return PhysioSnapshot(sleepQuality: sleep, flow: store.flowState, restingHRElevated: false)
    }

    private static let bottomAnchor = "companion.chat.bottom"
}
