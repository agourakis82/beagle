//
//  ChatScreen+Sheets.swift
//  BeagleCockpit — Companion chat unified sheet routing & conversation history drawer
//

import SwiftUI
import BeagleCore
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Sheet Routing

extension ChatScreen {
    @ViewBuilder
    func sheetContent(for sheet: ChatSheet) -> some View {
        switch sheet {
        case .history:
            ConversationDrawer(
                store: store,
                onOpenSettings: onOpenSettings.map { action in { pendingDrawerAction = action } }
            )
        case .goDeep(let prompt):
            GoDeepView(store: composerGoDeepStore, prompt: prompt)
        case .arrival:
            ArrivalReadingSheet(text: chegada.textoParaLeitura)
        #if os(iOS)
        case .camera:
            CameraImagePicker { image in
                if let jpeg = image.jpegData(compressionQuality: 0.88) {
                    attachedImageData = jpeg
                    attachedDocument = nil
                }
            }
            .ignoresSafeArea()
        case .documentScanner:
            DocumentCameraScanner { image in
                if let jpeg = image.jpegData(compressionQuality: 0.90) {
                    attachedImageData = jpeg
                    attachedDocument = nil
                }
            }
            .ignoresSafeArea()
        #endif
        }
    }
}

// MARK: - Sheets

/// The single sheet the chat screen can present. One enum-driven sheet avoids the SwiftUI
/// multiple-`.sheet` conflict (which silently broke the history drawer).
enum ChatSheet: Identifiable {
    case history
    case goDeep(String)   // prompt to explore
    case arrival          // full "enquanto você não estava" synthesis, read outside the chat
    #if os(iOS)
    case camera
    case documentScanner
    #endif
    var id: String {
        switch self {
        case .history: return "history"
        case .goDeep: return "goDeep"
        case .arrival: return "arrival"
        #if os(iOS)
        case .camera: return "camera"
        case .documentScanner: return "documentScanner"
        #endif
        }
    }
}

// MARK: - Arrival reading sheet

/// A síntese inteira da chegada, lida numa folha própria. Antes ela se expandia dentro do
/// chat e empurrava a conversa por quatro telas; aqui ela tem espaço sem tomar o da conversa.
/// Mesma voz (serifa) da fala dele, mas fora da lista de mensagens — a parede continua.
struct ArrivalReadingSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                MarkdownText(
                    text: text,
                    inkColor: BeagleTheme.companionInk.opacity(0.95),
                    bodyFont: .system(.body, design: .serif),
                    headingDesign: .serif,
                    lineSpacingPt: 6
                )
                .padding(BeagleSpacing.md)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .scrollEdgeEffectStyle(.hard, for: .top)
            .navigationTitle("Enquanto você não estava")
            .navigationBarTitleDisplayModeIfAvailable(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fechar") { dismiss() }
                        .accessibilityIdentifier("chat.arrival.sheet.closeButton")
                }
            }
            .preferredColorScheme(.dark)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - Conversation history drawer (Fase 1 polishes: search, rename, pin UI)

/// The thread list — tap to switch, swipe to delete, + to start fresh. Best-in-class history
/// (Claude/ChatGPT) so the chat is many conversations, not one.
///
/// Only conversations + Configurações live here. The companion's tools (Síntese, Fundo,
/// Insights, Dados, Trabalho, Projeto, "O que eu lembro de ti") moved to the Presença sheet
/// behind the avatar: conversations on the left, him in the middle.
struct ConversationDrawer: View {
    let store: ConversationStore
    var onOpenSettings: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var reloadToken = 0

    internal init(store: ConversationStore, onOpenSettings: (() -> Void)? = nil) {
        self.store = store
        self.onOpenSettings = onOpenSettings
    }

    var body: some View {
        NavigationStack {
            List {
                let threads = store.conversations()
                if threads.isEmpty {
                    Text("Nenhuma conversa ainda.")
                        .font(BeagleFont.footnote.font)
                        .foregroundStyle(BeagleTheme.textSecondary)
                } else {
                    ForEach(threads, id: \.id) { conv in
                        Button {
                            store.switchTo(conversationId: conv.id)
                            dismiss()
                        } label: {
                            HStack(spacing: BeagleSpacing.sm) {
                                if conv.pinned {
                                    Image(systemName: "pin.fill")
                                        .font(BeagleFont.caption2.font)
                                        .foregroundStyle(BeagleTheme.truthRemembered)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(conv.displayTitle)
                                        .font(BeagleFont.body.font)
                                        .foregroundStyle(BeagleTheme.companionInk)
                                        .lineLimit(1)
                                    // The interface is Portuguese regardless of the device
                                    // locale; without this an en device reads "1 minute ago".
                                    // Text(_:format:) takes its locale from the environment,
                                    // not from the format style, so set it there.
                                    Text(conv.updatedAt, format: .relative(presentation: .named))
                                        .environment(\.locale, Locale(identifier: "pt_BR"))
                                        .font(BeagleFont.caption2.font)
                                        .foregroundStyle(BeagleTheme.textSecondary)
                                }
                                Spacer()
                                if conv.id == store.currentConversationId {
                                    Image(systemName: "checkmark")
                                        .font(BeagleFont.caption.font.weight(.semibold))
                                        .foregroundStyle(BeagleTheme.truthObserved)
                                }
                            }
                        }
                        // The combined VoiceOver label ignores the environment locale and read
                        // "…, 10 seconds ago"; spell it out in Portuguese.
                        .accessibilityLabel(
                            "\(conv.displayTitle), \(conv.updatedAt.formatted(.relative(presentation: .named).locale(Locale(identifier: "pt_BR"))))"
                        )
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                store.deleteConversation(conv.id); reloadToken += 1
                            } label: { Label("Apagar", systemImage: "trash") }
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                store.togglePinned(conv.id); reloadToken += 1
                            } label: { Label("Fixar", systemImage: "pin") }
                            .tint(BeagleTheme.truthRemembered)
                        }
                    }
                }
                // Footer: settings only — the tools live in the Presença sheet (avatar).
                Section {
                    if onOpenSettings != nil {
                        Button { onOpenSettings?(); dismiss() } label: {
                            Label("Configurações", systemImage: "gearshape")
                        }
                        .foregroundStyle(BeagleTheme.companionInk.opacity(0.9))
                        .accessibilityIdentifier("chat.drawer.settingsButton")
                    }
                }
            }
            .id(reloadToken)
            .navigationTitle("Conversas")
            .navigationBarTitleDisplayMode(.inline)
            // Keep the native sheet material (the nice translucent glass) — just force dark so the
            // warm-white text reads. (Flattening to a solid canvas killed the material and the
            // tap targets; reverted.)
            .preferredColorScheme(.dark)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    // System toolbar styling: the custom caption/secondary grey had poor contrast.
                    Button("Fechar") { dismiss() }
                        .accessibilityIdentifier("chat.drawer.closeButton")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        store.newConversation(); dismiss()
                    } label: { Image(systemName: "square.and.pencil") }
                        .accessibilityLabel("Nova conversa")
                        .accessibilityIdentifier("chat.drawer.newChatButton")
                }
            }
        }
    }
}
