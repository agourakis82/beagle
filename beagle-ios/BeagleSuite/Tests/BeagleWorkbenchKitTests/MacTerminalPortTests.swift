#if os(macOS)
import AppKit
import Foundation
import SwiftTerm
import Testing
@testable import BeagleCore
@testable import BeagleWorkbenchKit

/// O porte da aba Terminais para o Mac.
@Suite(.serialized)
@MainActor
struct MacTerminalPortTests {

    private func terminal() -> FleetTerminalView {
        FleetTerminalView(frame: .init(x: 0, y: 0, width: 400, height: 200))
    }

    private func menuFor(
        _ tv: FleetTerminalView,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> NSMenu {
        let event = try #require(
            NSEvent.mouseEvent(
                with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ),
            "não consegui sintetizar o evento",
            sourceLocation: sourceLocation
        )
        return try #require(
            tv.menu(for: event),
            "sem menu, o clique direito continua não fazendo nada",
            sourceLocation: sourceLocation
        )
    }

    private func menuItem(
        _ menu: NSMenu,
        _ title: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> NSMenuItem {
        try #require(
            menu.items.first { $0.title == title },
            "faltou «\(title)»: \(menu.items.map(\.title))",
            sourceLocation: sourceLocation
        )
    }

    @Test func terminalProvidesContextMenu() throws {
        let tv = terminal()
        let m = try menuFor(tv)
        let titles = m.items.map(\.title)
        for expected in ["Copiar", "Colar", "Selecionar tudo", "Buscar…", "Limpar tela"] {
            #expect(titles.contains(expected), "faltou «\(expected)» no menu: \(titles)")
        }
        for i in m.items where !i.isSeparatorItem {
            #expect(i.action != nil, "«\(i.title)» sem ação")
            #expect(i.target === tv, "«\(i.title)» sem alvo — cairia na responder chain")
        }
    }

    @Test func copyStartsDisabledWithoutSelection() throws {
        let tv = terminal()
        let copyItem = try menuItem(try menuFor(tv), "Copiar")
        #expect(!copyItem.isEnabled, "sem seleção, Copiar não pode estar habilitado")
        #expect(!tv.validateMenuItem(copyItem), "e a validação tem que concordar")
    }

    @Test func pasteFollowsPasteboardState() throws {
        let tv = terminal()
        NSPasteboard.general.clearContents()
        #expect(!(try menuItem(try menuFor(tv), "Colar").isEnabled),
                "sem texto na área de transferência, Colar não promete nada")

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("oi", forType: .string)
        #expect(try menuItem(try menuFor(tv), "Colar").isEnabled)
    }

    @Test func firstClickInInactiveWindowIsAccepted() {
        #expect(terminal().acceptsFirstMouse(for: nil))
    }

    @Test func noDuplicateMenuShortcuts() throws {
        let m = try menuFor(terminal())
        let shortcuts = m.items
            .filter { !$0.isSeparatorItem && !$0.keyEquivalent.isEmpty }
            .map { "\($0.keyEquivalentModifierMask.rawValue)-\($0.keyEquivalent)" }
        #expect(shortcuts.count == Set(shortcuts).count, "atalho repetido no menu: \(shortcuts)")

        let clearItem = try menuItem(m, "Limpar tela")
        #expect(clearItem.keyEquivalent == "k")
        #expect(clearItem.keyEquivalentModifierMask.contains(.shift),
                "⌘K sem shift colidiria com trocar de sessão")
    }

    @Test func sessionSwitcherHasNotificationChannel() async {
        await confirmation("a view recebe o pedido de abrir a gaveta") { confirm in
            let obs = NotificationCenter.default.addObserver(
                forName: .openSessionSwitcher, object: nil, queue: .main
            ) { _ in confirm() }
            defer { NotificationCenter.default.removeObserver(obs) }
            NotificationCenter.default.post(name: .openSessionSwitcher, object: nil)
        }
    }
}
#endif
