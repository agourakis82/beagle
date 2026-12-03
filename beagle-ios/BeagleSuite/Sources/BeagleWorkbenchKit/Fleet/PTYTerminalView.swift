#if os(iOS) || os(macOS)
import SwiftUI
import SwiftTerm
#if canImport(AppKit)
import AppKit
#endif
import BeagleCore
#if os(iOS)
import UIKit
public typealias _PlatformViewRepresentable = UIViewRepresentable
#else
public typealias _PlatformViewRepresentable = NSViewRepresentable
#endif

/// Bridges a SwiftTerm `TerminalView` to a `PTYClient` (Loom `/ws/loom`).
public struct PTYTerminalView: _PlatformViewRepresentable {
    /// Whether this terminal corresponds to the currently visible lane.
    public var isActive: Bool = true

    private let client: PTYClient

    public init(client: PTYClient, isActive: Bool = true) {
        self.client = client
        self.isActive = isActive
    }

    public func makeCoordinator() -> Coordinator { Coordinator(client: client) }

    #if os(iOS)
    public func makeUIView(context: Context) -> TerminalView { context.coordinator.makeTerminal() }
    public func updateUIView(_ uiView: TerminalView, context: Context) {}
    #else
    /// Testable seam deciding whether `v` claims `ActiveTerminal` registration.
    public func registerIfActive(_ v: TerminalView) {
        if isActive { ActiveTerminal.register(v) }
    }

    public func makeNSView(context: Context) -> TerminalView {
        let v = context.coordinator.makeTerminal()
        registerIfActive(v)
        return v
    }

    public func updateNSView(_ nsView: TerminalView, context: Context) {
        guard let window = nsView.window,
              window.isKeyWindow,
              window.attachedSheet == nil,
              window.firstResponder !== nsView else { return }
        guard isActive else { return }
        registerIfActive(nsView)
        DispatchQueue.main.async { [weak nsView] in
            guard let v = nsView, let w = v.window,
                  w.isKeyWindow, w.attachedSheet == nil, w.firstResponder !== v else { return }
            w.makeFirstResponder(v)
        }
    }
    #endif

    @MainActor
    public final class Coordinator: NSObject, @preconcurrency TerminalViewDelegate {
        let client: PTYClient
        weak var terminal: TerminalView?

        init(client: PTYClient) { self.client = client }

        func makeTerminal() -> TerminalView {
            #if os(macOS)
            let tv = FleetTerminalView(frame: .zero)
            #else
            let tv = TerminalView(frame: .zero)
            #endif
            tv.terminalDelegate = self
            terminal = tv
            #if os(iOS)
            tv.nativeBackgroundColor = UIColor(red: 0.106, green: 0.078, blue: 0.149, alpha: 1)
            tv.nativeForegroundColor = UIColor(white: 0.92, alpha: 1)
            #else
            tv.nativeBackgroundColor = NSColor(srgbRed: 0.106, green: 0.078, blue: 0.149, alpha: 1)
            tv.nativeForegroundColor = NSColor(white: 0.92, alpha: 1)
            #endif
            client.onBytes = { [weak tv] bytes in
                tv?.feed(byteArray: bytes[...])
            }
            client.connect()
            let cols = tv.getTerminal().cols, rows = tv.getTerminal().rows
            if cols > 0 && rows > 0 { client.resize(cols: cols, rows: rows) }
            return tv
        }

        public func send(source: TerminalView, data: ArraySlice<UInt8>) {
            client.send(Data(data))
        }

        public func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            client.resize(cols: newCols, rows: newRows)
        }

        public func setTerminalTitle(source: TerminalView, title: String) {
            let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return }
            client.title = t
        }

        public func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        public func scrolled(source: TerminalView, position: Double) {}

        public func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
            guard let url = URL(string: link),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { return }
            #if canImport(AppKit)
            NSWorkspace.shared.open(url)
            #endif
        }

        public func clipboardCopy(source: TerminalView, content: Data) {
            guard let text = String(data: content, encoding: .utf8), !text.isEmpty else { return }
            #if canImport(AppKit)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            #elseif canImport(UIKit)
            UIPasteboard.general.string = text
            #endif
        }

        public func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

        public func bell(source: TerminalView) {
            #if canImport(AppKit)
            NSSound.beep()
            NSApp.requestUserAttention(.informationalRequest)
            #endif
            client.recordBell()
        }
    }
}
#endif
