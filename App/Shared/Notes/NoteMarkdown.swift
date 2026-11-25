import DottDesign
import SwiftUI

// Notes are stored as light Markdown in `Note.body`. This file parses it into
// display blocks, renders inline styling (**bold**, *italic*, `code`,
// ==highlight==), and implements the text edits the formatting bar makes.

// MARK: Blocks

struct NoteBlock: Identifiable, Equatable {
    enum Kind: Equatable {
        case heading(level: Int, itemCount: Int)
        case paragraph
        case bullet
        case numbered(marker: String)
        case check(done: Bool)
        case blank
    }

    /// The line index in the body: stable id, and where a checklist toggle writes.
    var id: Int
    var kind: Kind
    var text: String
    var indent: Int
}

enum NoteMarkdown {
    static func blocks(_ body: String) -> [NoteBlock] {
        let lines = body.components(separatedBy: "\n")
        var blocks: [NoteBlock] = lines.enumerated().map { index, line in parse(line, index: index) }
        // A heading shows how many list items sit under it ("See 4").
        for i in blocks.indices {
            guard case .heading(let level, _) = blocks[i].kind else { continue }
            var count = 0
            var j = i + 1
            while j < blocks.count {
                switch blocks[j].kind {
                case .heading: j = blocks.count; continue
                case .bullet, .numbered, .check: count += 1
                default: break
                }
                j += 1
            }
            blocks[i].kind = .heading(level: level, itemCount: count)
        }
        // Collapse runs of blank lines into one.
        return blocks.enumerated().filter { i, block in
            !(block.kind == .blank && i > 0 && blocks[i - 1].kind == .blank)
        }.map(\.element)
    }

    static func parse(_ raw: String, index: Int) -> NoteBlock {
        let leading = raw.prefix { $0 == " " || $0 == "\t" }
        let indent = leading.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2
        let line = String(raw.dropFirst(leading.count))
        func block(_ kind: NoteBlock.Kind, _ text: Substring) -> NoteBlock {
            // A list marker with nothing after it yet reads as a blank line.
            if kind != .paragraph, text.trimmingCharacters(in: .whitespaces).isEmpty {
                return NoteBlock(id: index, kind: .blank, text: "", indent: 0)
            }
            return NoteBlock(id: index, kind: kind, text: String(text), indent: indent)
        }

        if line.trimmingCharacters(in: .whitespaces).isEmpty {
            return block(.blank, "")
        }
        for level in (1...3).reversed() {
            let marker = String(repeating: "#", count: level) + " "
            if line.hasPrefix(marker) { return block(.heading(level: level, itemCount: 0), line.dropFirst(marker.count)) }
        }
        for open in ["- [ ] ", "* [ ] "] where line.hasPrefix(open) {
            return block(.check(done: false), line.dropFirst(open.count))
        }
        for done in ["- [x] ", "- [X] ", "* [x] ", "* [X] "] where line.hasPrefix(done) {
            return block(.check(done: true), line.dropFirst(done.count))
        }
        for bullet in ["- ", "* ", "• "] where line.hasPrefix(bullet) {
            return block(.bullet, line.dropFirst(bullet.count))
        }
        let digits = line.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 3 {
            let rest = line.dropFirst(digits.count)
            if rest.hasPrefix(". ") || rest.hasPrefix(") ") {
                return block(.numbered(marker: String(digits)), rest.dropFirst(2))
            }
        }
        return block(.paragraph, Substring(line))
    }

    /// Flips the checkbox on line `index` ("- [ ] " ⇄ "- [x] ").
    static func toggleCheck(in body: String, line index: Int) -> String {
        var lines = body.components(separatedBy: "\n")
        guard lines.indices.contains(index) else { return body }
        let line = lines[index]
        if let r = line.range(of: "[ ] ") {
            lines[index] = line.replacingCharacters(in: r, with: "[x] ")
        } else if let r = line.range(of: "[x] ") ?? line.range(of: "[X] ") {
            lines[index] = line.replacingCharacters(in: r, with: "[ ] ")
        }
        return lines.joined(separator: "\n")
    }

    /// The first line of real text, without Markdown markers (list rows and cards).
    static func snippet(_ body: String, limit: Int = 140) -> String {
        for block in blocks(body) where block.kind != .blank {
            let plain = plainText(block.text)
            if !plain.isEmpty { return String(plain.prefix(limit)) }
        }
        return ""
    }

    static func plainText(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "==", with: "")
        t = t.replacingOccurrences(of: "**", with: "")
        t = t.replacingOccurrences(of: "`", with: "")
        return t.trimmingCharacters(in: .whitespaces)
    }
}

// MARK: Inline styling

/// Marks the runs a `HighlighterRenderer` draws a highlighter swipe behind.
struct HighlightMark: TextAttribute {}

/// Draws a slightly tilted highlighter swipe behind `HighlightMark` runs, then the text.
struct HighlighterRenderer: TextRenderer {
    var opacity: Double = 0.55

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        for line in layout {
            for run in line where run[HighlightMark.self] != nil {
                let rect = run.typographicBounds.rect.insetBy(dx: -2.5, dy: 1)
                var swipe = ctx
                swipe.translateBy(x: rect.midX, y: rect.midY)
                swipe.rotate(by: .degrees(-0.6))
                let local = CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height)
                swipe.fill(RoundedRectangle(cornerRadius: 2.5).path(in: local), with: .color(Dott.highlighter.opacity(opacity)))
            }
        }
        for line in layout {
            for run in line { ctx.draw(run) }
        }
    }
}

enum InlineMarkdown {
    /// `**bold**`, `*italic*`, `` `code` `` and `==highlight==` as one Text.
    static func text(_ source: String) -> Text {
        let parts = source.components(separatedBy: "==")
        let unmatchedTail = parts.count.isMultiple(of: 2)
        var result = Text(verbatim: "")
        for (i, part) in parts.enumerated() {
            let isTail = i == parts.count - 1
            let highlighted = !i.isMultiple(of: 2) && !(isTail && unmatchedTail)
            let raw = (!i.isMultiple(of: 2) && !highlighted) ? "==" + part : part
            guard !raw.isEmpty else { continue }
            var piece = Text(attributed(raw))
            if highlighted { piece = piece.customAttribute(HighlightMark()) }
            result = Text("\(result)\(piece)")
        }
        return result
    }

    private static func attributed(_ s: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: s, options: options)) ?? AttributedString(s)
    }
}

// MARK: Editing

/// The line-level edits behind the formatting bar and list continuation.
enum MarkdownEditing {
    enum LineStyle {
        case heading, bullet, checklist

        var prefix: String {
            switch self {
            case .heading: "## "
            case .bullet: "- "
            case .checklist: "- [ ] "
            }
        }
    }

    /// Markers a line can start with; the first (longest) match is replaced.
    private static let lineMarkers = ["- [ ] ", "- [x] ", "- [X] ", "### ", "## ", "# ", "- ", "* ", "• "]

    /// Applies `style` to every line of `block`, or removes it when every line already has it.
    /// Returns the new block and how much the first line grew (UTF-16), for the caret.
    static func toggleLines(_ block: String, _ style: LineStyle) -> (String, Int) {
        var lines = block.components(separatedBy: "\n")
        let allHave = lines.allSatisfy { line in
            let t = line.trimmingLeadingSpaces
            return t.hasPrefix(style.prefix) && !(style == .bullet && isChecklist(t))
        }
        var firstDelta = 0
        for i in lines.indices {
            let line = lines[i]
            let indent = String(line.prefix { $0 == " " || $0 == "\t" })
            var content = String(line.dropFirst(indent.count))
            if let marker = lineMarkers.first(where: { content.hasPrefix($0) }) {
                content.removeFirst(marker.count)
            }
            lines[i] = indent + (allHave ? content : style.prefix + content)
            if i == 0 { firstDelta = lines[i].utf16.count - line.utf16.count }
        }
        return (lines.joined(separator: "\n"), firstDelta)
    }

    /// For a list line: whether it has no text yet, and the marker the next line starts with.
    static func listItem(_ line: String) -> (isEmpty: Bool, next: String)? {
        let indent = String(line.prefix { $0 == " " || $0 == "\t" })
        let content = String(line.dropFirst(indent.count))
        if let m = ["- [ ] ", "- [x] ", "- [X] "].first(where: content.hasPrefix) {
            return (content.count == m.count, indent + "- [ ] ")
        }
        if let m = ["- ", "* ", "• "].first(where: content.hasPrefix) {
            return (content.count == m.count, indent + m)
        }
        let digits = content.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 3, content.dropFirst(digits.count).hasPrefix(". "), let n = Int(digits) {
            return (content.count == digits.count + 2, indent + "\(n + 1). ")
        }
        return nil
    }

    private static func isChecklist(_ line: String) -> Bool {
        line.hasPrefix("- [ ] ") || line.hasPrefix("- [x] ") || line.hasPrefix("- [X] ")
    }
}

extension String {
    var trimmingLeadingSpaces: String { String(drop { $0 == " " || $0 == "\t" }) }
}
