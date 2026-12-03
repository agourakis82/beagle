import Foundation

public extension Notification.Name {
    /// Opens the session switcher sheet from the macOS menu bar (`⌘K`).
    static let openSessionSwitcher = Notification.Name("openSessionSwitcher")
    /// Opens the active lane from the Terminals tab in a dedicated floating window (`⌘T`).
    static let openLaneInWindow = Notification.Name("openLaneInWindow")
}

#if os(macOS)
import AppKit
import SwiftTerm

/// Weak registry of the currently active `TerminalView`, allowing menu commands (`⌘C`, `⌘V`,
/// `⌘F`, font zoom, clear screen) to reach the visible terminal even when AppKit focus sits on
/// the `NavigationSplitView` sidebar.
@MainActor
public enum ActiveTerminal {
    public private(set) static weak var view: TerminalView?

    /// Registers `v` as the active terminal view.
    public static func register(_ v: TerminalView) { view = v }

    /// Runs `action` on the active terminal view, returning `false` when none is registered.
    @discardableResult
    public static func withActive(_ action: (TerminalView) -> Void) -> Bool {
        guard let v = view else { return false }
        action(v)
        return true
    }
}

// MARK: - App-level TerminalView actions (font zoom & local screen clear)

extension TerminalView {
    private static let fontStep: CGFloat = 1
    private static let minFontSize: CGFloat = 8
    private static let maxFontSize: CGFloat = 32
    private static var defaultFontSizes: [ObjectIdentifier: CGFloat] = [:]

    private func setFontSize(_ target: CGFloat) {
        let current = font
        let clamped = max(Self.minFontSize, min(Self.maxFontSize, target))
        guard abs(clamped - current.pointSize) > 0.01 else { return }
        if Self.defaultFontSizes[ObjectIdentifier(self)] == nil {
            Self.defaultFontSizes[ObjectIdentifier(self)] = current.pointSize
        }
        font = NSFont(descriptor: current.fontDescriptor, size: clamped) ?? current
    }

    @objc public func increaseFontSize(_ sender: Any?) { setFontSize(font.pointSize + Self.fontStep) }
    @objc public func decreaseFontSize(_ sender: Any?) { setFontSize(font.pointSize - Self.fontStep) }
    @objc public func resetFontSize(_ sender: Any?) {
        guard let original = Self.defaultFontSizes[ObjectIdentifier(self)] else { return }
        setFontSize(original)
    }

    /// Clears the local rendered terminal buffer without sending `^L` over the remote PTY socket.
    @objc public func clearScreen(_ sender: Any?) {
        terminal.resetToInitialState()
        needsDisplay = true
    }
}

// MARK: - Menu command dispatchers

/// Dispatches `sel` to `ActiveTerminal.view` first, falling back to the AppKit responder chain.
@MainActor
@discardableResult
public func sendToActiveTerminal(_ sel: Selector, from: Any? = nil) -> Bool {
    if let v = ActiveTerminal.view, v.responds(to: sel) {
        _ = v.perform(sel, with: from)
        return true
    }
    return NSApp.sendAction(sel, to: nil, from: from)
}

/// Dispatches an `NSFindPanelAction` wrapped in an `NSMenuItem` tag as required by `SwiftTerm`.
@MainActor
public func sendFindAction(_ action: NSFindPanelAction) -> Bool {
    let item = NSMenuItem()
    item.tag = Int(action.rawValue)
    return sendToActiveTerminal(#selector(TerminalView.performFindPanelAction(_:)), from: item)
}

@MainActor @discardableResult public func copyFromActiveTerminal() -> Bool {
    sendToActiveTerminal(#selector(TerminalView.copy(_:)))
}

/// Reads plain or rich text from `NSPasteboard.general` and feeds it directly to the active terminal.
@MainActor @discardableResult public func pasteToActiveTerminal() -> Bool {
    guard let v = ActiveTerminal.view else { return false }
    guard let text = pasteboardPlainText(), !text.isEmpty else { return false }
    v.send(txt: text)
    return true
}

/// Extracts plain text from `NSPasteboard.general`, falling back to RTF/HTML conversion when needed.
@MainActor public func pasteboardPlainText() -> String? {
    let pb = NSPasteboard.general
    if let t = pb.string(forType: .string), !t.isEmpty { return t }
    for pbType in [NSPasteboard.PasteboardType.rtf, .html] {
        if let d = pb.data(forType: pbType),
           let a = try? NSAttributedString(data: d, options: [:], documentAttributes: nil),
           !a.string.isEmpty {
            return a.string
        }
    }
    return nil
}

@MainActor @discardableResult public func selectAllInActiveTerminal() -> Bool {
    sendToActiveTerminal(#selector(TerminalView.selectAll(_:)))
}
#endif
