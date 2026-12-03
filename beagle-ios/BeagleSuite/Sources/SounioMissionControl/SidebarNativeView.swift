#if os(macOS)
import AppKit
import SwiftUI

/// Native AppKit sidebar for Sounio Mission Control (`NSView` with direct `mouseDown` handling
/// so stacked `NSHostingView` terminal views cannot swallow sidebar clicks).
final class SidebarNativeView: NSView {
    var sections: [MissionControlSection] = [] { didSet { needsLayout = true; needsDisplay = true } }
    var selected: MissionControlSection? { didSet { needsDisplay = true } }
    var onSelect: ((MissionControlSection) -> Void)?

    private var rowFrames: [(section: MissionControlSection, frame: NSRect)] = []
    private let rowHeight: CGFloat = 46
    private var hovered: MissionControlSection?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        rowFrames = sections.enumerated().map { (i, s) in
            (s, NSRect(x: 8, y: CGFloat(i) * rowHeight + 8, width: bounds.width - 16, height: rowHeight - 6))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill()
        for (s, frame) in rowFrames {
            let bg: NSColor = s == selected
                ? NSColor.controlAccentColor.withAlphaComponent(0.22)
                : (s == hovered ? NSColor.labelColor.withAlphaComponent(0.06) : .clear)
            bg.setFill()
            NSBezierPath(roundedRect: frame, xRadius: 6, yRadius: 6).fill()

            if let img = NSImage(systemSymbolName: s.icon, accessibilityDescription: s.title) {
                var img2 = img
                img2 = img2.withSymbolConfiguration(.init(pointSize: 13, weight: .medium)) ?? img
                img2.isTemplate = true
                let iconRect = NSRect(x: frame.minX + 8, y: frame.minY + (frame.height - 16) / 2, width: 16, height: 16)
                NSColor.labelColor.withAlphaComponent(0.85).set()
                img2.draw(in: iconRect)
            }

            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: .regular),
                .foregroundColor: NSColor.labelColor,
            ]
            (s.title as NSString).draw(at: NSPoint(x: frame.minX + 32, y: frame.minY + 6), withAttributes: titleAttrs)

            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
            (s.question as NSString).draw(at: NSPoint(x: frame.minX + 32, y: frame.minY + 24), withAttributes: subAttrs)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let hit = rowFrames.first(where: { $0.frame.contains(p) }) else { return }
        selected = hit.section
        onSelect?(hit.section)
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let h = rowFrames.first(where: { $0.frame.contains(p) })?.section
        if h != hovered { hovered = h; needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        if hovered != nil {
            hovered = nil
            needsDisplay = true
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
        )
    }

    // MARK: - Accessibility

    override func accessibilityChildren() -> [Any]? {
        rowFrames.map { s, frame in
            let el = SidebarRowAccessibilityElement(section: s) { [weak self] chosen in
                self?.selected = chosen
                self?.onSelect?(chosen)
            }
            el.setAccessibilityRole(.button)
            el.setAccessibilityLabel("\(s.title), \(s.question)")
            el.setAccessibilityFrameInParentSpace(frame)
            el.setAccessibilityParent(self)
            el.setAccessibilitySelected(s == selected)
            return el
        }
    }

    override func isAccessibilityElement() -> Bool { false }
}

private final class SidebarRowAccessibilityElement: NSAccessibilityElement {
    private let section: MissionControlSection
    private let onPress: (MissionControlSection) -> Void

    init(section: MissionControlSection, onPress: @escaping (MissionControlSection) -> Void) {
        self.section = section
        self.onPress = onPress
        super.init()
    }

    override func accessibilityPerformPress() -> Bool {
        onPress(section)
        return true
    }
}

struct SidebarNativeRepresentable: NSViewRepresentable {
    let sections: [MissionControlSection]
    @Binding var selection: MissionControlSection

    init(sections: [MissionControlSection], selection: Binding<MissionControlSection>) {
        self.sections = sections
        self._selection = selection
    }

    func makeNSView(context: Context) -> SidebarNativeView {
        let v = SidebarNativeView()
        v.sections = sections
        v.selected = selection
        v.onSelect = { selection = $0 }
        return v
    }

    func updateNSView(_ v: SidebarNativeView, context: Context) {
        v.sections = sections
        if v.selected != selection { v.selected = selection }
    }
}
#endif
