#if os(macOS)
import SwiftUI

/// Procedural Mission Control app icon artwork (loom motif: vertical warp strands with one amber-lit strand).
struct AppIconArt: View {
    /// Simplified 5-strand variant with thicker strokes for sizes ≤ 32pt (Dock, ⌘Tab, titlebar).
    var isCompact = false

    private var strandCount: Int { isCompact ? 5 : 11 }
    private var litIndex: Int { strandCount / 2 }

    private static let topBackground = Color(red: 0.075, green: 0.090, blue: 0.135)
    private static let bottomBackground = Color(red: 0.031, green: 0.039, blue: 0.063)
    private static let amber = Color(red: 1.00, green: 0.76, blue: 0.34)
    private static let strandColor = Color(white: 1.0, opacity: 0.20)

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let margin = side * 0.16
            let area = side - margin * 2
            let step = area / CGFloat(strandCount - 1)
            let strokeWidth = max(1, side * (isCompact ? 0.055 : 0.022))

            ZStack {
                LinearGradient(colors: [Self.topBackground, Self.bottomBackground],
                               startPoint: .top, endPoint: .bottom)

                ForEach(0..<strandCount, id: \.self) { i in
                    let x = margin + CGFloat(i) * step
                    let inset = isCompact ? area * 0.08 : area * (0.06 + 0.05 * abs(sin(Double(i) * 1.7)))
                    let isLit = i == litIndex
                    RoundedRectangle(cornerRadius: strokeWidth / 2)
                        .fill(isLit ? Self.amber : Self.strandColor)
                        .frame(width: strokeWidth, height: area - inset)
                        .position(x: x, y: side / 2)
                        .shadow(color: isLit ? Self.amber.opacity(0.55) : .clear,
                                radius: side * 0.045)
                }

                RoundedRectangle(cornerRadius: strokeWidth / 2)
                    .fill(Color(white: 1.0, opacity: 0.38))
                    .frame(width: area, height: strokeWidth * 0.85)
                    .position(x: side / 2, y: side / 2 + area * 0.055)

                Circle()
                    .fill(Self.amber)
                    .frame(width: strokeWidth * 2.4, height: strokeWidth * 2.4)
                    .shadow(color: Self.amber.opacity(0.8), radius: side * 0.05)
                    .position(x: margin + CGFloat(litIndex) * step, y: side / 2 + area * 0.055)
            }
            .frame(width: side, height: side)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
#endif
