//
//  MemoryLensDetailView.swift
//  BeagleCockpit — "O que eu lembro de ti"
//
//  The differentiator neither Kimi nor MiniMax has: a screen showing what the companion actually
//  knows about the user, in its own warm voice — not a raw memory dump. Asks the SAME personal-voice
//  companion pipeline (BeagleClient.chat, space:"personal" → biography/`## Agora` grounding) already
//  proven live, so the answer is a narrative, not a snippet list; renders via the MarkdownText
//  renderer built for chat replies. A follow-up composer lets the user drill in ("o que você sabe
//  sobre o Sounio?"). (`/api/memory/query` — raw ranked snippets — isn't publicly proxied; only
//  reachable over the tailnet, so it's not used here.)
//

import SwiftUI
import BeagleCore

struct MemoryLensDetailView: View {
    /// Read-only: gives the opening/follow-up questions a real `lastContactAt`, so the server
    /// knows this ISN'T the first conversation — without it the model frames itself as meeting
    /// the user for the first time and hedges hard ("isso eu ainda não tenho, primeira vez que
    /// conversamos"), which reads as shallow even though the biography grounding is rich.
    let store: ConversationStore
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [MemoryLensEntry] = []
    @State private var draft = ""
    @State private var loading = true
    @FocusState private var focused: Bool

    private static let openingQuery =
        "O que você sabe sobre mim? Resuma o que lembra de mim de forma organizada — quem sou, " +
        "o que faço, meus projetos, meu jeito — em tópicos curtos e claros, em português."

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: BeagleSpacing.lg) {
                        ForEach(entries) { entry in
                            entryView(entry).id(entry.id)
                        }
                        if loading {
                            loadingSkeleton
                        }
                        Color.clear.frame(height: 8).id("bottom")
                    }
                    .padding(BeagleSpacing.md)
                }
                // Text scrolled under the inline title was colliding with it; a hard edge
                // effect gives the title region a defined backing.
                .scrollEdgeEffectStyle(.hard, for: .top)
                .onChange(of: entries.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
            .background(BeagleTheme.surface0.ignoresSafeArea())
            .safeAreaBar(edge: .bottom) { followUpComposer }
            .navigationTitle("O que eu lembro de ti")
            .navigationBarTitleDisplayModeIfAvailable(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    // System toolbar styling: the custom caption/secondary grey had poor contrast.
                    Button("Fechar") { dismiss() }
                }
            }
        }
        .task {
            guard entries.isEmpty else { return }
            await ask(Self.openingQuery, showAsUserTurn: false)
        }
    }

    @ViewBuilder
    private func entryView(_ entry: MemoryLensEntry) -> some View {
        if let question = entry.question {
            Text(question)
                .font(BeagleFont.footnote.font.weight(.semibold))
                .foregroundStyle(BeagleTheme.textSecondary)
        }
        MarkdownText(text: entry.answer, inkColor: BeagleTheme.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
        if entry.failed, let retryQuestion = entry.retryQuestion {
            // A failed lookup reads as a failure, with the way back — not as a memory.
            Button {
                entries.removeAll { $0.id == entry.id }
                Task { await ask(retryQuestion, showAsUserTurn: entry.question != nil) }
            } label: {
                Label("tentar de novo", systemImage: "arrow.clockwise")
                    .font(BeagleFont.footnote.font.weight(.semibold))
                    .foregroundStyle(BeagleTheme.truthObserved)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(loading)
            .accessibilityIdentifier("memory.retryButton")
        }
        Divider().overlay(BeagleTheme.textTertiary.opacity(0.15))
    }

    /// Shape of an answer while it's being looked up: the wait has a form and a sentence,
    /// instead of a lone spinner for the ~50s the narrative read can take.
    private var loadingSkeleton: some View {
        VStack(alignment: .leading, spacing: BeagleSpacing.sm) {
            Text("Vasculhando o que lembro… isso pode levar um minuto.")
                .font(BeagleFont.footnote.font)
                .foregroundStyle(BeagleTheme.textSecondary)
            ForEach(0..<5, id: \.self) { i in
                RoundedRectangle(cornerRadius: 4)
                    .fill(BeagleTheme.textPrimary.opacity(0.08))
                    .frame(height: 12)
                    .frame(maxWidth: i == 4 ? 180 : .infinity, alignment: .leading)
            }
        }
        .padding(.top, BeagleSpacing.sm)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Buscando o que lembro de ti")
    }

    private var isDraftEmpty: Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var followUpComposer: some View {
        HStack(spacing: BeagleSpacing.xs) {
            TextField("Pergunta o que eu lembro…", text: $draft, axis: .vertical)
                .font(BeagleFont.body.font)
                .lineLimit(1...4)
                .focused($focused)
                .padding(.horizontal, BeagleSpacing.sm)
                .padding(.vertical, BeagleSpacing.xs)
            Button {
                let q = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !q.isEmpty else { return }
                draft = ""
                Task { await ask(q, showAsUserTurn: true) }
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(BeagleFont.title2.font.weight(.regular))
                    .foregroundStyle(BeagleTheme.truthObserved)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Don't look armed while there's nothing to send (or an answer is still loading).
            .disabled(isDraftEmpty || loading)
            .opacity(isDraftEmpty || loading ? 0.35 : 1)
            .accessibilityLabel("Perguntar")
        }
        .padding(BeagleSpacing.sm)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: BeagleRadius.lg))
        .overlay(RoundedRectangle(cornerRadius: BeagleRadius.lg).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5))
        .padding(.horizontal, BeagleSpacing.md)
        .padding(.bottom, BeagleSpacing.sm)
    }

    private func ask(_ question: String, showAsUserTurn: Bool) async {
        loading = true
        // `/api/memory/query` returns raw ranked snippets (not prose) and isn't publicly proxied —
        // it only works over the tailnet. `.personalNarrative` rides the SAME companion pipeline
        // already proven live (space: "personal" → biography/`## Agora` grounding, public-reachable,
        // authenticated), so it gives a warm narrative answer instead of a snippet dump.
        let lastContact = store.conversations().map(\.updatedAt).max()
        let result = await ExocortexQuery.ask(question, mode: .personalNarrative(lastContactAt: lastContact))
        loading = false
        let answer = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let failed = result.failed || answer.isEmpty
        entries.append(MemoryLensEntry(
            question: showAsUserTurn ? question : nil,
            answer: failed ? "Não consegui buscar a memória agora." : answer,
            failed: failed,
            retryQuestion: failed ? question : nil
        ))
    }
}

private struct MemoryLensEntry: Identifiable {
    let id = UUID()
    let question: String?
    let answer: String
    var failed = false
    /// The exact question to re-ask when the user taps "tentar de novo".
    var retryQuestion: String?
}
