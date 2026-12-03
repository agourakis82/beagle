#if os(macOS)
import AppKit
import SwiftTerm

/// AppKit subclass of `SwiftTerm.TerminalView` adding context menus (`NSMenu`), `acceptsFirstMouse`,
/// and non-intrusive click-to-focus (`NSClickGestureRecognizer`) on macOS.
public final class FleetTerminalView: TerminalView, NSMenuItemValidation {

    // MARK: - Mouse

    /// Ensures the first click in an inactive window reaches the terminal rather than being swallowed.
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Context menu

    public override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        m.autoenablesItems = false

        m.addItem(menuItem("Copiar", #selector(copySelection(_:)), "c", isEnabled: hasSelection))
        m.addItem(menuItem("Colar", #selector(pasteClipboard(_:)), "v", isEnabled: hasPasteboardText))
        m.addItem(menuItem("Selecionar tudo", #selector(selectAllText(_:)), "a"))
        m.addItem(.separator())
        m.addItem(menuItem("Buscar…", #selector(showFind(_:)), "f"))
        m.addItem(.separator())
        m.addItem(menuItem("Aumentar fonte", #selector(increaseFontSize(_:)), "+"))
        m.addItem(menuItem("Diminuir fonte", #selector(decreaseFontSize(_:)), "-"))
        m.addItem(menuItem("Tamanho original", #selector(resetFontSize(_:)), "0"))
        m.addItem(.separator())
        m.addItem(menuItem("Limpar tela", #selector(clearScreen(_:)), "k", modifiers: [.command, .shift]))
        return m
    }

    private func menuItem(
        _ title: String,
        _ action: Selector,
        _ keyEquivalent: String,
        modifiers: NSEvent.ModifierFlags = .command,
        isEnabled: Bool = true
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        item.isEnabled = isEnabled
        return item
    }

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(copySelection(_:)):  return hasSelection
        case #selector(pasteClipboard(_:)): return hasPasteboardText
        default: return true
        }
    }

    private var hasSelection: Bool { selectedRange().length > 0 }

    private var hasPasteboardText: Bool {
        pasteboardPlainText()?.isEmpty == false
    }

    // MARK: - Actions

    @objc private func copySelection(_ sender: Any?) { _ = copyFromActiveTerminal() }
    @objc private func pasteClipboard(_ sender: Any?) { _ = pasteToActiveTerminal() }
    @objc private func selectAllText(_ sender: Any?) { _ = selectAllInActiveTerminal() }
    @objc private func showFind(_ sender: Any?) { _ = sendFindAction(.showFindPanel) }

    // MARK: - Focus

    private var focusInstalled = false

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard !focusInstalled else { return }
        focusInstalled = true
        let click = NSClickGestureRecognizer(target: self, action: #selector(claimFocus(_:)))
        click.delaysPrimaryMouseButtonEvents = false
        click.buttonMask = 0x1
        addGestureRecognizer(click)
    }

    @objc private func claimFocus(_ sender: NSClickGestureRecognizer) {
        if window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }
    }
}
#endif
