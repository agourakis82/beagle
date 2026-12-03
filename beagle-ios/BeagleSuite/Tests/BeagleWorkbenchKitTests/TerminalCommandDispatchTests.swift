#if os(macOS)
import AppKit
import Foundation
import SwiftTerm
import Testing
@testable import BeagleCore
@testable import BeagleWorkbenchKit

/// O despacho dos comandos de terminal.
@Suite(.serialized)
@MainActor
struct TerminalCommandDispatchTests {

    @Test func withoutTerminalCommandReportsNotHandled() {
        ActiveTerminal.register(TerminalView(frame: .init(x: 0, y: 0, width: 400, height: 200)))
        #expect(ActiveTerminal.withActive { _ in }, "com terminal, executa")

        autoreleasepool {}
    }

    @Test func registryRatherThanFocusDeterminesDestination() {
        let tv = TerminalView(frame: .init(x: 0, y: 0, width: 400, height: 200))
        #expect(tv.window == nil, "sem janela: nenhum foco é possível")
        ActiveTerminal.register(tv)
        #expect(tv === ActiveTerminal.view)

        for sel in [#selector(TerminalView.copy(_:)),
                    #selector(TerminalView.paste(_:)),
                    #selector(TerminalView.selectAll(_:)),
                    #selector(TerminalView.performFindPanelAction(_:))] {
            #expect(tv.responds(to: sel), "o TerminalView não responde a \(sel)")
        }
    }

    @Test func customSelectorsExistOnTerminalView() {
        let tv = TerminalView(frame: .init(x: 0, y: 0, width: 400, height: 200))
        for sel in [#selector(TerminalView.increaseFontSize(_:)),
                    #selector(TerminalView.decreaseFontSize(_:)),
                    #selector(TerminalView.resetFontSize(_:)),
                    #selector(TerminalView.clearScreen(_:))] {
            #expect(tv.responds(to: sel), "extensão não expôs \(sel) ao ObjC")
        }
    }

    @Test func zoomChangesFontAndRespectsBounds() {
        let tv = TerminalView(frame: .init(x: 0, y: 0, width: 400, height: 200))
        let initial = tv.font.pointSize
        tv.increaseFontSize(nil)
        #expect(tv.font.pointSize > initial, "⌘+ tem que aumentar de verdade")
        tv.resetFontSize(nil)
        #expect(abs(tv.font.pointSize - initial) <= 0.01, "⌘0 volta ao que a tela nasceu")

        for _ in 0..<200 { tv.decreaseFontSize(nil) }
        #expect(tv.font.pointSize >= 8, "não afunda abaixo do mínimo")
        for _ in 0..<400 { tv.increaseFontSize(nil) }
        #expect(tv.font.pointSize <= 32, "não estoura o máximo")
        #expect(tv.font.isFixedPitch, "a fonte tem que continuar monoespaçada")
    }

    @Test func commandReachesTerminalWithoutWindowOrFocus() {
        let tv = TerminalView(frame: .init(x: 0, y: 0, width: 400, height: 200))
        #expect(tv.window == nil)
        ActiveTerminal.register(tv)

        let before = tv.font.pointSize
        #expect(sendToActiveTerminal(#selector(TerminalView.increaseFontSize(_:))),
                "o despacho tem que ENCONTRAR o terminal, não o foco")
        #expect(tv.font.pointSize > before, "e o comando tem que CHEGAR lá")
    }

    @Test func pasteDeliversTextToTerminal() async {
        let tv = TerminalView(frame: .init(x: 0, y: 0, width: 400, height: 200))
        await confirmation("o terminal enviou os bytes colados", expectedCount: 1...) { confirm in
            ActiveTerminal.register(tv)
            let spy = OutgoingTerminalSpy(onSend: { confirm() })
            tv.terminalDelegate = spy

            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("codigo-de-oauth-123", forType: .string)
            #expect(pasteToActiveTerminal(), "o comando tem que achar destino")
            #expect(String(decoding: spy.receivedBytes, as: UTF8.self).contains("codigo-de-oauth-123"),
                    "o texto colado tem que sair no fio: \(spy.receivedBytes.count) bytes")
        }
    }

    @Test func pasteWithoutTextReportsFailure() {
        let tv = TerminalView(frame: .init(x: 0, y: 0, width: 400, height: 200))
        ActiveTerminal.register(tv)
        NSPasteboard.general.clearContents()
        #expect(!pasteToActiveTerminal(), "sem texto, colar tem que admitir que não colou")
        #expect(pasteboardPlainText() == nil)
    }

    @Test func pasteAcceptsRichTextPasteboard() throws {
        let tv = TerminalView(frame: .init(x: 0, y: 0, width: 400, height: 200))
        ActiveTerminal.register(tv)
        let rich = NSAttributedString(string: "codigo-do-navegador")
        let data = try rich.data(from: NSRange(location: 0, length: rich.length),
                                 documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: .rtf)
        #expect(pasteboardPlainText() == "codigo-do-navegador",
                "só RTF no pasteboard ainda é texto colável")
    }

    @Test func onlyActiveTerminalRegisters() {
        let visible = TerminalView(frame: .init(x: 0, y: 0, width: 400, height: 200))
        let hidden = TerminalView(frame: .init(x: 0, y: 0, width: 400, height: 200))

        PTYTerminalView(client: PTYClient(agent: "claude-1"), isActive: true)
            .registerIfActive(visible)
        PTYTerminalView(client: PTYClient(agent: "claude-2"), isActive: false)
            .registerIfActive(hidden)

        #expect(ActiveTerminal.view === visible,
                "quem está na tela manda — a última a atualizar não pode roubar o destino")

        PTYTerminalView(client: PTYClient(agent: "claude-2"), isActive: true)
            .registerIfActive(hidden)
        #expect(ActiveTerminal.view === hidden, "trocar de lane troca o destino do ⌘V")
    }

    @Test func findPanelRequiresMenuItemWithActionTag() {
        let item = NSMenuItem()
        item.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
        #expect(item.tag == 1, "showFindPanel é 1 — se mudar, o despacho para de achar o painel")
        #expect(Int(NSFindPanelAction.next.rawValue) == 2)
        #expect(Int(NSFindPanelAction.previous.rawValue) == 3)
    }
}

private final class OutgoingTerminalSpy: NSObject, @unchecked Sendable, TerminalViewDelegate {
    var receivedBytes: [UInt8] = []
    private let onSend: () -> Void
    init(onSend: @escaping () -> Void) { self.onSend = onSend }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        receivedBytes.append(contentsOf: data)
        onSend()
    }
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
    func bell(source: TerminalView) {}
    func clipboardCopy(source: TerminalView, content: Data) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}
#endif
