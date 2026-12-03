#if os(macOS)
import AppKit
import SwiftUI

/// Pre-resolved chip model for the native AppKit terminal lane tab bar.
public struct AgentChip: Equatable {
    public let agent: String
    public let opened: Bool
    public let active: Bool
    public let stateColor: Color
    public let familyColor: Color
    public let title: String?
    public let hasUnread: Bool
    public let hasPendingBell: Bool

    public init(
        agent: String,
        opened: Bool,
        active: Bool,
        stateColor: Color,
        familyColor: Color,
        title: String?,
        hasUnread: Bool,
        hasPendingBell: Bool
    ) {
        self.agent = agent
        self.opened = opened
        self.active = active
        self.stateColor = stateColor
        self.familyColor = familyColor
        self.title = title
        self.hasUnread = hasUnread
        self.hasPendingBell = hasPendingBell
    }
}

/// Native AppKit lane tab bar (`NSView` with direct `mouseDown` handling to avoid stacked
/// `NSHostingView` mouse hit-testing regressions alongside terminal views).
final class AgentTabBarContentView: NSView {
    var chips: [AgentChip] = [] { didSet { rebuild() } }
    var onSelect: ((String) -> Void)?

    private var chipFrames: [(agent: String, frame: NSRect)] = []
    private let chipHeight: CGFloat = 28
    private let hPad: CGFloat = 12
    private let gap: CGFloat = 8

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func rebuild() {
        var x: CGFloat = 8
        var frames: [(String, NSRect)] = []
        for c in chips {
            let w = widthFor(c)
            frames.append((c.agent, NSRect(x: x, y: 6, width: w, height: chipHeight)))
            x += w + gap
        }
        chipFrames = frames
        let newWidth = max(x + 8, superview?.bounds.width ?? x + 8)
        if newWidth != frame.width {
            let offset = enclosingScrollView?.contentView.bounds.origin
            frame.size.width = newWidth
            if let offset { enclosingScrollView?.contentView.scroll(to: offset) }
        }
        needsDisplay = true
    }

    private func widthFor(_ c: AgentChip) -> CGFloat {
        let nameW = (c.agent as NSString)
            .size(withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)]).width
        var w = nameW + hPad * 2
        if c.opened { w += 12 }
        if c.hasPendingBell || c.hasUnread { w += 6 }
        return w
    }

    override func draw(_ dirtyRect: NSRect) {
        for (agent, frame) in chipFrames {
            guard let c = chips.first(where: { $0.agent == agent }) else { continue }
            let path = NSBezierPath(roundedRect: frame, xRadius: frame.height / 2, yRadius: frame.height / 2)
            NSColor(c.active ? Color(red: 1.0, green: 0.76, blue: 0.27).opacity(0.22)
                              : Color.white.opacity(0.06)).setFill()
            path.fill()
            if c.active {
                NSColor(Color(red: 1.0, green: 0.76, blue: 0.27).opacity(0.6)).setStroke()
                path.lineWidth = 1
                path.stroke()
            }

            var tx = frame.minX + hPad
            if c.opened {
                NSColor(c.stateColor).setFill()
                let dot = NSRect(x: tx, y: frame.midY - 3, width: 6, height: 6)
                NSBezierPath(ovalIn: dot).fill()
                tx += 12
            }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: NSColor(Color.white.opacity(0.92)),
            ]
            (agent as NSString).draw(at: NSPoint(x: tx, y: frame.minY + 7), withAttributes: attrs)

            if c.hasPendingBell || c.hasUnread {
                NSColor(Color(red: 1.0, green: 0.76, blue: 0.27)).setFill()
                let b = NSRect(x: frame.maxX - 6, y: frame.minY - 2, width: 8, height: 8)
                NSBezierPath(ovalIn: b).fill()
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let hit = chipFrames.first(where: { $0.frame.contains(p) })
        guard let hit else { return }
        onSelect?(hit.agent)
    }
}

/// SwiftUI bridge wrapping `AgentTabBarContentView` in a native horizontal `NSScrollView`.
public struct AgentTabBarNative: NSViewRepresentable {
    let chips: [AgentChip]
    let onSelect: (String) -> Void

    public init(chips: [AgentChip], onSelect: @escaping (String) -> Void) {
        self.chips = chips
        self.onSelect = onSelect
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let content = AgentTabBarContentView(frame: .zero)
        content.onSelect = onSelect

        let scroll = NSScrollView()
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = false
        scroll.drawsBackground = false
        scroll.documentView = content
        scroll.automaticallyAdjustsContentInsets = false
        return scroll
    }

    public func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let content = scroll.documentView as? AgentTabBarContentView else { return }
        if content.chips != chips { content.chips = chips }
        content.frame.size.height = scroll.bounds.height
    }
}
#endif
