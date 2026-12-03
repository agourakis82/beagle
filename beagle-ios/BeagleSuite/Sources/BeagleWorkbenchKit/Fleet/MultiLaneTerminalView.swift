#if os(macOS)
import AppKit
import SwiftUI
import SwiftTerm
import BeagleCore

/// Persistent AppKit container caching one `FleetTerminalView` per opened lane so switching
/// lanes swaps subviews in-place without tearing down the SwiftTerm scrollback buffer or stacked
/// `NSHostingView`s.
public struct MultiLaneTerminalView: NSViewRepresentable {
    let store: FleetTerminalStore

    public init(store: FleetTerminalStore) { self.store = store }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        return container
    }

    public func updateNSView(_ container: NSView, context: Context) {
        let coord = context.coordinator
        coord.prune(keeping: Set(store.opened))

        let active = store.activeAgent
        guard store.opened.contains(active) else {
            if !container.subviews.isEmpty { container.subviews.forEach { $0.removeFromSuperview() } }
            return
        }
        let tv = coord.terminal(for: active, client: store.client(for: active))
        ActiveTerminal.register(tv)
        if container.subviews.first !== tv {
            container.subviews.forEach { $0.removeFromSuperview() }
            tv.frame = container.bounds
            tv.autoresizingMask = [.width, .height]
            container.addSubview(tv)
            tv.needsLayout = true
            tv.needsDisplay = true
            tv.layer?.setNeedsDisplay()
            container.needsDisplay = true
        }

        guard let window = container.window,
              window.isKeyWindow, window.attachedSheet == nil,
              window.firstResponder !== tv else { return }
        DispatchQueue.main.async { [weak tv, weak window] in
            guard let tv, let window, window.isKeyWindow, window.attachedSheet == nil,
                  window.firstResponder !== tv else { return }
            window.makeFirstResponder(tv)
        }
    }

    @MainActor
    public final class Coordinator: NSObject {
        private var terminals: [String: FleetTerminalView] = [:]
        private var bridges: [String: PTYTerminalBridge] = [:]

        func terminal(for agent: String, client: PTYClient) -> FleetTerminalView {
            if let existing = terminals[agent] { return existing }

            let tv = FleetTerminalView(frame: .zero)
            let bridge = PTYTerminalBridge(client: client)
            tv.terminalDelegate = bridge
            bridges[agent] = bridge

            tv.nativeBackgroundColor = NSColor(srgbRed: 0.106, green: 0.078, blue: 0.149, alpha: 1)
            tv.nativeForegroundColor = NSColor(white: 0.92, alpha: 1)

            client.onBytes = { [weak tv] bytes in tv?.feed(byteArray: bytes[...]) }
            client.connect()
            let cols = tv.getTerminal().cols, rows = tv.getTerminal().rows
            if cols > 0 && rows > 0 { client.resize(cols: cols, rows: rows) }

            terminals[agent] = tv
            return tv
        }

        /// Releases cached `FleetTerminalView`s and bridges for lanes no longer in `store.opened`.
        func prune(keeping openAgents: Set<String>) {
            for key in terminals.keys where !openAgents.contains(key) {
                terminals[key]?.removeFromSuperview()
                terminals.removeValue(forKey: key)
                bridges.removeValue(forKey: key)
            }
        }
    }
}

/// Per-lane `TerminalViewDelegate` forwarding terminal events to its dedicated `PTYClient`.
@MainActor
final class PTYTerminalBridge: NSObject, @preconcurrency TerminalViewDelegate {
    let client: PTYClient
    init(client: PTYClient) { self.client = client }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        client.send(Data(data))
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        client.resize(cols: newCols, rows: newRows)
    }

    func setTerminalTitle(source: TerminalView, title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        client.title = t
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}

    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard let url = URL(string: link),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return }
        NSWorkspace.shared.open(url)
    }

    func clipboardCopy(source: TerminalView, content: Data) {
        guard let text = String(data: content, encoding: .utf8), !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    func bell(source: TerminalView) {
        NSSound.beep()
        NSApp.requestUserAttention(.informationalRequest)
        client.recordBell()
    }
}
#endif
