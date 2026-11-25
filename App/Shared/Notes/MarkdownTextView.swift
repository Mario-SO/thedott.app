import DottDesign
import SwiftUI
#if os(macOS)
import AppKit
typealias PlatformTextView = NSTextView
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformTextView = UITextView
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
#endif

// The note body's editor: a native text view (NSTextView / UITextView) holding
// the raw Markdown, styled live (serif headings, faint list markers, bold,
// highlighter) without ever changing the characters. Formatting and list
// continuation go through the text system, so the caret and undo stay right.

/// Lets the formatting bar act on the editor.
@MainActor
final class MarkdownEditorController {
    fileprivate weak var textView: PlatformTextView?
    private var pending: [(MarkdownEditorController) -> Void] = []
    fileprivate var onChange: ((String) -> Void)?

    var isAttached: Bool { textView != nil }

    /// Runs `action` now, or once the editor is on screen.
    func perform(_ action: @escaping (MarkdownEditorController) -> Void) {
        if textView?.window != nil { action(self) } else { pending.append(action) }
    }

    fileprivate func attached() {
        guard textView?.window != nil else { return }
        let actions = pending
        pending.removeAll()
        actions.forEach { $0(self) }
    }

    func focus(atEnd: Bool = true) {
        guard let tv = textView else { return }
        #if os(macOS)
        tv.window?.makeFirstResponder(tv)
        #else
        tv.becomeFirstResponder()
        #endif
        if atEnd { selectedRange = NSRange(location: string.length, length: 0) }
    }

    // MARK: Primitives (UTF-16 ranges, like the text system)

    var string: NSString {
        #if os(macOS)
        (textView?.string ?? "") as NSString
        #else
        (textView?.text ?? "") as NSString
        #endif
    }

    var selectedRange: NSRange {
        get { textView?.selectedRange ?? NSRange(location: 0, length: 0) }
        set {
            #if os(macOS)
            textView?.setSelectedRange(newValue)
            textView?.scrollRangeToVisible(newValue)
            #else
            textView?.selectedRange = newValue
            #endif
        }
    }

    /// Replaces text through the text system (undoable), then reports the change.
    func replace(_ range: NSRange, with text: String) {
        guard let tv = textView else { return }
        #if os(macOS)
        guard tv.shouldChangeText(in: range, replacementString: text) else { return }
        tv.textStorage?.replaceCharacters(in: range, with: text)
        tv.didChangeText()
        #else
        guard let start = tv.position(from: tv.beginningOfDocument, offset: range.location),
              let end = tv.position(from: start, offset: range.length),
              let textRange = tv.textRange(from: start, to: end) else { return }
        tv.replace(textRange, withText: text)
        onChange?(tv.text)
        #endif
    }

    // MARK: Formatting

    /// Heading / bullet / checklist on every line the selection touches.
    func toggle(_ style: MarkdownEditing.LineStyle) {
        let ns = string
        let sel = selectedRange
        let paragraph = ns.paragraphRange(for: sel)
        var block = ns.substring(with: paragraph)
        if block.hasSuffix("\n") { block.removeLast() }
        let blockRange = NSRange(location: paragraph.location, length: (block as NSString).length)
        let (newBlock, firstDelta) = MarkdownEditing.toggleLines(block, style)
        replace(blockRange, with: newBlock)
        if sel.length == 0 {
            selectedRange = NSRange(location: max(paragraph.location, sel.location + firstDelta), length: 0)
        } else {
            selectedRange = NSRange(location: paragraph.location, length: (newBlock as NSString).length)
        }
    }

    /// Wraps the selection in `marker` (`**`, `==`), unwraps it, or opens a pair at the caret.
    func wrap(_ marker: String) {
        let ns = string
        let sel = selectedRange
        let m = (marker as NSString).length
        if sel.location >= m, NSMaxRange(sel) + m <= ns.length,
           ns.substring(with: NSRange(location: sel.location - m, length: m)) == marker,
           ns.substring(with: NSRange(location: NSMaxRange(sel), length: m)) == marker {
            let inner = ns.substring(with: sel)
            replace(NSRange(location: sel.location - m, length: sel.length + 2 * m), with: inner)
            selectedRange = NSRange(location: sel.location - m, length: sel.length)
            return
        }
        let inner = ns.substring(with: sel)
        replace(sel, with: marker + inner + marker)
        selectedRange = NSRange(location: sel.location + m, length: sel.length)
    }

    /// Return at the end of a list line: continue the list, or end it on an empty item.
    /// Returns true when it handled the newline.
    fileprivate func handleNewline(at range: NSRange) -> Bool {
        guard range.length == 0 else { return false }
        let ns = string
        let lineRange = ns.lineRange(for: NSRange(location: range.location, length: 0))
        var line = ns.substring(with: lineRange)
        if line.hasSuffix("\n") { line.removeLast() }
        // Only at the end of the line.
        guard range.location == lineRange.location + (line as NSString).length,
              let item = MarkdownEditing.listItem(line) else { return false }
        if item.isEmpty {
            replace(NSRange(location: lineRange.location, length: (line as NSString).length), with: "")
            selectedRange = NSRange(location: lineRange.location, length: 0)
        } else {
            let insert = "\n" + item.next
            replace(range, with: insert)
            selectedRange = NSRange(location: range.location + (insert as NSString).length, length: 0)
        }
        return true
    }
}

// MARK: View

struct MarkdownTextView {
    @Binding var text: String
    var controller: MarkdownEditorController
    var fontSize: CGFloat
    var accent: Color
    var onEscape: () -> Void = {}

    final class Coordinator: NSObject {
        var parent: MarkdownTextView
        var isUpdating = false
        init(_ parent: MarkdownTextView) { self.parent = parent }

        @MainActor
        func textChanged(_ tv: PlatformTextView) {
            #if os(macOS)
            let value = tv.string
            #else
            let value = tv.text ?? ""
            if tv.markedTextRange == nil { style(tv) }
            #endif
            #if os(macOS)
            if !tv.hasMarkedText() { style(tv) }
            #endif
            if parent.text != value { parent.text = value }
        }

        @MainActor
        func style(_ tv: PlatformTextView) {
            #if os(macOS)
            guard let storage = tv.textStorage else { return }
            #else
            let storage = tv.textStorage
            #endif
            MarkdownStyler.apply(to: storage, fontSize: parent.fontSize, accent: PlatformColor(parent.accent))
            tv.typingAttributes = MarkdownStyler.baseAttributes(fontSize: parent.fontSize)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
}

#if os(macOS)
extension MarkdownTextView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSTextView {
        let tv = AttachingTextView(usingTextLayoutManager: false)
        tv.onWindow = { [weak controller] in controller?.attached() }
        tv.delegate = context.coordinator
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isContinuousSpellCheckingEnabled = true
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        tv.insertionPointColor = PlatformColor(accent)
        tv.string = text
        controller.textView = tv
        controller.onChange = { [weak coordinator = context.coordinator] value in
            if coordinator?.parent.text != value { coordinator?.parent.text = value }
        }
        context.coordinator.style(tv)
        return tv
    }

    func updateNSView(_ tv: NSTextView, context: Context) {
        context.coordinator.parent = self
        if tv.string != text {
            // Changed elsewhere (an agent, sync): take it, keeping the caret where possible.
            let sel = tv.selectedRange()
            tv.string = text
            tv.setSelectedRange(NSRange(location: min(sel.location, (text as NSString).length), length: 0))
            context.coordinator.style(tv)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView tv: NSTextView, context: Context) -> CGSize? {
        // Measure a copy: SwiftUI probes several widths, and the live text
        // container must keep following the view's real width.
        let width = max(40, proposal.width ?? 560)
        guard let storage = tv.textStorage else { return nil }
        let bounds = storage.boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return CGSize(width: width, height: max(ceil(bounds.height) + fontSize, 120))
    }
}

/// Tells the controller when it lands in a window (so queued actions can run).
private final class AttachingTextView: NSTextView {
    var onWindow: (() -> Void)?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onWindow?() }
    }
    override func didChangeText() {
        super.didChangeText()
        invalidateIntrinsicContentSize()
    }
}

extension MarkdownTextView.Coordinator: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) {
        guard let tv = notification.object as? NSTextView else { return }
        MainActor.assumeIsolated { textChanged(tv) }
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
        guard text == "\n" else { return true }
        return MainActor.assumeIsolated { !parent.controller.handleNewline(at: range) }
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            MainActor.assumeIsolated { parent.onEscape() }
            return true
        }
        return false
    }
}
#else
extension MarkdownTextView: UIViewRepresentable {
    func makeUIView(context: Context) -> UITextView {
        let tv = AttachingTextView()
        tv.onWindow = { [weak controller] in controller?.attached() }
        tv.delegate = context.coordinator
        tv.isScrollEnabled = false
        tv.backgroundColor = .clear
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        tv.smartDashesType = .no
        tv.smartQuotesType = .no
        tv.smartInsertDeleteType = .no
        tv.tintColor = PlatformColor(accent)
        tv.text = text
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        controller.textView = tv
        controller.onChange = { [weak coordinator = context.coordinator, weak tv] _ in
            if let tv { coordinator?.textChanged(tv) }
        }
        context.coordinator.style(tv)
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        context.coordinator.parent = self
        if tv.text != text {
            let sel = tv.selectedRange
            tv.text = text
            tv.selectedRange = NSRange(location: min(sel.location, (text as NSString).length), length: 0)
            context.coordinator.style(tv)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView tv: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 320
        let size = tv.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(size.height + fontSize, 120))
    }
}

private final class AttachingTextView: UITextView {
    var onWindow: (() -> Void)?
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { onWindow?() }
    }
}

extension MarkdownTextView.Coordinator: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        textChanged(textView)
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard text == "\n" else { return true }
        return !parent.controller.handleNewline(at: range)
    }
}
#endif

// MARK: Live styling

/// Styles raw Markdown in place: attributes only, never characters.
@MainActor
enum MarkdownStyler {
    static func baseAttributes(fontSize: CGFloat) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        paragraph.paragraphSpacing = 2
        return [
            .font: PlatformFont.systemFont(ofSize: fontSize),
            .foregroundColor: ink,
            .paragraphStyle: paragraph,
        ]
    }

    #if os(macOS)
    static var ink: PlatformColor { .labelColor }
    static var faint: PlatformColor { .tertiaryLabelColor }
    static var soft: PlatformColor { .secondaryLabelColor }
    #else
    static var ink: PlatformColor { .label }
    static var faint: PlatformColor { .tertiaryLabel }
    static var soft: PlatformColor { .secondaryLabel }
    #endif

    static func serif(_ size: CGFloat, italic: Bool) -> PlatformFont {
        let base = PlatformFont.systemFont(ofSize: size)
        #if os(macOS)
        var descriptor = base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor
        if italic { descriptor = descriptor.withSymbolicTraits(.italic) }
        return PlatformFont(descriptor: descriptor, size: size) ?? base
        #else
        var descriptor = base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor
        if italic { descriptor = descriptor.withSymbolicTraits(.traitItalic) ?? descriptor }
        return PlatformFont(descriptor: descriptor, size: size)
        #endif
    }

    static func bold(_ size: CGFloat) -> PlatformFont { .systemFont(ofSize: size, weight: .semibold) }

    private static let boldPattern = try! NSRegularExpression(pattern: #"\*\*(?=\S)(.+?)\*\*"#)
    private static let highlightPattern = try! NSRegularExpression(pattern: #"==(?=\S)(.+?)=="#)
    private static let codePattern = try! NSRegularExpression(pattern: #"`([^`\n]+)`"#)

    static func apply(to storage: NSTextStorage, fontSize: CGFloat, accent: PlatformColor) {
        let ns = storage.string as NSString
        let full = NSRange(location: 0, length: ns.length)
        storage.beginEditing()
        storage.setAttributes(baseAttributes(fontSize: fontSize), range: full)
        let faint = self.faint, soft = self.soft
        let headingFonts = [serif(fontSize + 10, italic: false), serif(fontSize + 6, italic: true), serif(fontSize + 3, italic: true)]
        let numberFont = serif(fontSize + 2, italic: false)

        ns.enumerateSubstrings(in: full, options: [.byLines, .substringNotRequired]) { _, lineRange, _, _ in
            let line = ns.substring(with: lineRange)
            let indent = line.prefix { $0 == " " || $0 == "\t" }.utf16.count
            let body = String(line.dropFirst(line.prefix { $0 == " " || $0 == "\t" }.count))
            func marker(_ length: Int, color: PlatformColor = faint) {
                storage.addAttribute(.foregroundColor, value: color, range: NSRange(location: lineRange.location + indent, length: length))
            }
            if let hashes = ["### ", "## ", "# "].first(where: body.hasPrefix) {
                storage.addAttribute(.font, value: headingFonts[hashes.count - 2], range: lineRange)
                marker(hashes.utf16.count)
            } else if let box = ["- [ ] ", "- [x] ", "- [X] "].first(where: body.hasPrefix) {
                marker(box.utf16.count, color: box == "- [ ] " ? soft : accent)
                if box != "- [ ] " {
                    let rest = NSRange(location: lineRange.location + indent + box.utf16.count, length: lineRange.length - indent - box.utf16.count)
                    storage.addAttributes([.foregroundColor: faint, .strikethroughStyle: NSUnderlineStyle.single.rawValue], range: rest)
                }
            } else if let dash = ["- ", "* ", "• "].first(where: body.hasPrefix) {
                marker(dash.utf16.count, color: soft)
            } else {
                let digits = body.prefix { $0.isNumber }
                if !digits.isEmpty, body.dropFirst(digits.count).hasPrefix(". ") {
                    storage.addAttributes([.foregroundColor: accent, .font: numberFont],
                                          range: NSRange(location: lineRange.location + indent, length: digits.utf16.count + 1))
                }
            }
        }

        for match in boldPattern.matches(in: storage.string, range: full) {
            storage.addAttribute(.font, value: bold(fontSize), range: match.range(at: 1))
            fadeMarkers(storage, match, markerLength: 2)
        }
        let highlight = PlatformColor(Dott.highlighter).withAlphaComponent(0.5)
        for match in highlightPattern.matches(in: storage.string, range: full) {
            storage.addAttribute(.backgroundColor, value: highlight, range: match.range(at: 1))
            fadeMarkers(storage, match, markerLength: 2)
        }
        for match in codePattern.matches(in: storage.string, range: full) {
            #if os(macOS)
            let mono = PlatformFont.monospacedSystemFont(ofSize: fontSize - 1, weight: .regular)
            #else
            let mono = PlatformFont.monospacedSystemFont(ofSize: fontSize - 1, weight: .regular)
            #endif
            storage.addAttribute(.font, value: mono, range: match.range(at: 1))
            fadeMarkers(storage, match, markerLength: 1)
        }
        storage.endEditing()
    }

    private static func fadeMarkers(_ storage: NSTextStorage, _ match: NSTextCheckingResult, markerLength: Int) {
        let r = match.range
        storage.addAttribute(.foregroundColor, value: faint, range: NSRange(location: r.location, length: markerLength))
        storage.addAttribute(.foregroundColor, value: faint, range: NSRange(location: NSMaxRange(r) - markerLength, length: markerLength))
    }
}
