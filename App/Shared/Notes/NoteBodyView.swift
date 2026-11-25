import DottDesign
import SwiftUI

/// The rendered note: serif headings, bullets, numbered lines, checklists that
/// toggle on click/tap, bold and highlighter marks. Tapping text starts editing.
struct NoteBodyView: View {
    var markdown: String
    var accent: Color
    var onToggle: (Int) -> Void
    var onEdit: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let blocks = NoteMarkdown.blocks(markdown)
        VStack(alignment: .leading, spacing: 0) {
            if blocks.allSatisfy({ $0.kind == .blank }) {
                Text("Start writing…")
                    .foregroundStyle(Dott.inkFaint)
                    .padding(.vertical, 4)
            }
            ForEach(Array(blocks.enumerated()), id: \.element.id) { position, block in
                row(block, previous: position > 0 ? blocks[position - 1].kind : nil)
            }
        }
        .font(.system(size: Self.bodySize))
        .foregroundStyle(Dott.ink)
        .lineSpacing(4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: onEdit)
        .accessibilityAction(named: "Edit", onEdit)
    }

    #if os(macOS)
    static let bodySize: CGFloat = 14.5
    #else
    static let bodySize: CGFloat = 16
    #endif

    @ViewBuilder
    private func row(_ block: NoteBlock, previous: NoteBlock.Kind?) -> some View {
        let inline = InlineMarkdown.text(block.text)
            .textRenderer(HighlighterRenderer(opacity: scheme == .dark ? 0.42 : 0.6))
        let leading = CGFloat(block.indent) * 20

        switch block.kind {
        case .blank:
            Color.clear.frame(height: 10)

        case .heading(let level, let count):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                inline
                    .font(DottFont.display(level == 1 ? 28 : level == 2 ? 23 : 19, italic: level >= 2))
                if count > 0 {
                    Text("\(count)")
                        .font(DottFont.mono(10))
                        .foregroundStyle(Dott.inkFaint)
                }
            }
            .padding(.top, previous == nil || previous == .blank ? 6 : 14)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)

        case .paragraph:
            inline
                .padding(.leading, leading)
                .padding(.vertical, 2)
                .fixedSize(horizontal: false, vertical: true)

        case .bullet:
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle()
                    .fill(Dott.inkSoft)
                    .frame(width: 4.5, height: 4.5)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4.5 }
                    .frame(width: 10)
                inline.fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, leading + 2)
            .padding(.vertical, 2.5)

        case .numbered(let marker):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(marker)
                    .font(DottFont.display(Self.bodySize + 3))
                    .foregroundStyle(accent.opacity(0.85))
                    .frame(minWidth: 14, alignment: .trailing)
                inline.fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, leading)
            .padding(.vertical, 2.5)

        case .check(let done):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                TodoCheckbox(isOn: Binding(get: { done }, set: { _ in onToggle(block.id) }), color: accent, size: 17)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                inline
                    .strikethrough(done, color: Dott.inkFaint)
                    .foregroundStyle(done ? Dott.inkFaint : Dott.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, leading)
            .padding(.vertical, 3.5)
        }
    }
}
