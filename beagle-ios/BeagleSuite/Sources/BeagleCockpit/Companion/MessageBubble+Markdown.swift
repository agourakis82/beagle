//
//  MessageBubble+Markdown.swift
//  BeagleCockpit — Companion chat
//

import SwiftUI
import BeagleCore
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Markdown rendering (zero-dependency, themed)

/// A lightweight GitHub-flavored-markdown renderer for companion replies — fenced code blocks
/// (with copy + horizontal scroll), headings, bullet/numbered lists, blockquotes, pipe tables,
/// horizontal rules, and inline emphasis/links/inline-code. Block structure is hand-parsed;
/// inline runs go through `AttributedString(markdown:)`. Tolerant of streaming (an unclosed
/// code fence renders as a code block up to the current text).
struct MarkdownText: View {
    let text: String
    var inkColor: Color = BeagleTheme.companionInk
    /// A fala dele é para LER, não para escanear: serifa e entrelinha de leitura.
    var bodyFont: Font = BeagleFont.body.font
    /// Match headings to the body voice: a serif reply gets serif headings, not sans titles
    /// dropped into the middle of his letter.
    var headingDesign: Font.Design = .default
    var lineSpacingPt: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: BeagleSpacing.sm) {
            ForEach(Array(MarkdownBlock.parse(text).enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .font(bodyFont)
        .lineSpacing(lineSpacingPt)
        .foregroundStyle(inkColor)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .paragraph(let s):
            Text(mdInline(s)).fixedSize(horizontal: false, vertical: true)
        case .heading(let level, let s):
            Text(mdInline(s))
                .font(headingFont(level)).fontWeight(.bold)
                .fixedSize(horizontal: false, vertical: true)
        case .bullet(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(inkColor.opacity(0.55))
                        Text(mdInline(item)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .numbered(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(i + 1).").monospacedDigit().foregroundStyle(inkColor.opacity(0.55))
                        Text(mdInline(item)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .quote(let s):
            HStack(spacing: BeagleSpacing.sm) {
                RoundedRectangle(cornerRadius: 1.5).fill(inkColor.opacity(0.3)).frame(width: 3)
                Text(mdInline(s)).foregroundStyle(BeagleTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .code(let lang, let body):
            CodeBlockView(language: lang, code: body)
        case .table(let header, let rows):
            MarkdownTableView(header: header, rows: rows, ink: inkColor)
        case .rule:
            Divider().overlay(inkColor.opacity(0.15))
        }
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .system(.title2, design: headingDesign, weight: .bold)
        case 2: return .system(.title3, design: headingDesign, weight: .semibold)
        default: return .system(.headline, design: headingDesign)
        }
    }
}

/// Inline markdown → AttributedString (bold/italic/`code`/links). Falls back to plain on failure.
fileprivate func mdInline(_ s: String) -> AttributedString {
    (try? AttributedString(
        markdown: s,
        options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    )) ?? AttributedString(s)
}

// MARK: Markdown block model + parser

fileprivate enum MarkdownBlock {
    case paragraph(String)
    case heading(Int, String)
    case bullet([String])
    case numbered([String])
    case quote(String)
    case code(String?, String)        // language, body
    case table([String], [[String]])  // header cells, rows
    case rule

    static func parse(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        let lines = text.components(separatedBy: "\n")
        var i = 0
        var para: [String] = []
        func flush() {
            let joined = para.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { blocks.append(.paragraph(joined)) }
            para.removeAll()
        }
        while i < lines.count {
            let raw = lines[i]
            let t = raw.trimmingCharacters(in: .whitespaces)

            if t.hasPrefix("```") {                                   // fenced code
                flush()
                let lang = String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var body: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    body.append(lines[i]); i += 1
                }
                i += 1   // consume closing fence (or run past end on stream)
                blocks.append(.code(lang.isEmpty ? nil : lang, body.joined(separator: "\n")))
                continue
            }
            if t == "---" || t == "***" || t == "___" {              // horizontal rule
                flush(); blocks.append(.rule); i += 1; continue
            }
            if let h = heading(t) {                                  // # heading
                flush(); blocks.append(.heading(h.0, h.1)); i += 1; continue
            }
            if t.contains("|"), i + 1 < lines.count, isSeparator(lines[i + 1]) {   // pipe table
                flush()
                let header = cells(t)
                var rows: [[String]] = []
                i += 2
                while i < lines.count {
                    let rt = lines[i].trimmingCharacters(in: .whitespaces)
                    if rt.isEmpty || !rt.contains("|") { break }
                    rows.append(cells(rt)); i += 1
                }
                blocks.append(.table(header, rows)); continue
            }
            if isBullet(t) {                                          // - bullet list
                flush()
                var items: [String] = []
                while i < lines.count, isBullet(lines[i].trimmingCharacters(in: .whitespaces)) {
                    items.append(stripBullet(lines[i].trimmingCharacters(in: .whitespaces))); i += 1
                }
                blocks.append(.bullet(items)); continue
            }
            if isNumbered(t) {                                       // 1. numbered list
                flush()
                var items: [String] = []
                while i < lines.count, isNumbered(lines[i].trimmingCharacters(in: .whitespaces)) {
                    items.append(stripNumber(lines[i].trimmingCharacters(in: .whitespaces))); i += 1
                }
                blocks.append(.numbered(items)); continue
            }
            if t.hasPrefix(">") {                                    // > blockquote
                flush()
                var buf: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    let s = lines[i].trimmingCharacters(in: .whitespaces)
                    buf.append(String(s.dropFirst()).trimmingCharacters(in: .whitespaces)); i += 1
                }
                blocks.append(.quote(buf.joined(separator: "\n"))); continue
            }
            if t.isEmpty { flush(); i += 1; continue }               // paragraph break
            para.append(raw); i += 1
        }
        flush()
        return blocks
    }

    private static func heading(_ s: String) -> (Int, String)? {
        guard s.hasPrefix("#") else { return nil }
        var n = 0
        for ch in s { if ch == "#" { n += 1 } else { break } }
        guard (1...6).contains(n) else { return nil }
        let after = s.dropFirst(n)
        guard after.first == " " || after.isEmpty else { return nil }
        return (n, after.trimmingCharacters(in: .whitespaces))
    }
    private static func isBullet(_ s: String) -> Bool {
        s.hasPrefix("- ") || s.hasPrefix("* ") || s.hasPrefix("+ ")
    }
    private static func stripBullet(_ s: String) -> String {
        String(s.dropFirst(2)).trimmingCharacters(in: .whitespaces)
    }
    private static func isNumbered(_ s: String) -> Bool {
        let head = s.prefix(while: { $0 != " " })
        return head.hasSuffix(".") && head.count > 1 && head.dropLast().allSatisfy(\.isNumber)
    }
    private static func stripNumber(_ s: String) -> String {
        if let r = s.range(of: ". ") { return String(s[r.upperBound...]).trimmingCharacters(in: .whitespaces) }
        return s
    }
    private static func isSeparator(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.contains("-"), t.contains("|") else { return false }
        return t.allSatisfy { "|-: ".contains($0) }
    }
    private static func cells(_ s: String) -> [String] {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") { t.removeLast() }
        return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

// MARK: Code block (copyable, horizontally scrollable)

fileprivate struct CodeBlockView: View {
    let language: String?
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text((language?.isEmpty == false ? language! : "código"))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(BeagleTheme.textTertiary)
                Spacer()
                Button {
                    #if canImport(UIKit)
                    UIPasteboard.general.string = code
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    #endif
                    withAnimation(.snappy(duration: 0.2)) { copied = true }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        Text(copied ? "copiado" : "copiar")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(copied ? BeagleTheme.truthObserved : BeagleTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, BeagleSpacing.sm)
            .padding(.vertical, 6)

            Divider().overlay(Color.white.opacity(0.06))

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(BeagleTheme.companionInk)
                    .textSelection(.enabled)
                    .padding(BeagleSpacing.sm)
            }
        }
        .background(BeagleTheme.auroraNight.opacity(0.55), in: RoundedRectangle(cornerRadius: BeagleRadius.md))
        .overlay(RoundedRectangle(cornerRadius: BeagleRadius.md).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
    }
}

// MARK: Pipe table

fileprivate struct MarkdownTableView: View {
    let header: [String]
    let rows: [[String]]
    let ink: Color

    var body: some View {
        let cols = max(header.count, rows.map(\.count).max() ?? 0)
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: BeagleSpacing.md, verticalSpacing: 6) {
                GridRow {
                    ForEach(0..<cols, id: \.self) { c in
                        Text(header[safe: c] ?? "")
                            .font(BeagleFont.footnote.font.weight(.semibold))
                            .foregroundStyle(ink)
                    }
                }
                Divider().gridCellColumns(cols).overlay(ink.opacity(0.2))
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(0..<cols, id: \.self) { c in
                            Text(mdInline(row[safe: c] ?? ""))
                                .font(BeagleFont.footnote.font)
                                .foregroundStyle(ink.opacity(0.9))
                        }
                    }
                }
            }
            .padding(BeagleSpacing.sm)
        }
        .background(BeagleTheme.companionSurface.opacity(0.4), in: RoundedRectangle(cornerRadius: BeagleRadius.md))
        .textSelection(.enabled)
    }
}

fileprivate extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
