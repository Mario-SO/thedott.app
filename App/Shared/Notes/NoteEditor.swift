import DottDesign
import DottModel
import SwiftData
import SwiftUI

/// One note on a clean white (dark: graphite) canvas: a breadcrumb, a big serif
/// title, the list chip, and the body — rendered Markdown that turns into a
/// plain text editor when you click into it. A floating glass bar formats the
/// text and adds decorations.
struct NoteEditor: View {
    @Bindable var note: Note
    /// Called after the user deletes the note from the editor's menu.
    var onDelete: () -> Void = {}
    /// Start in the editor with the title focused (a brand-new note).
    var startEditing = false

    @Environment(\.modelContext) private var context
    @Query(sort: [SortDescriptor(\Area.order), SortDescriptor(\Area.name)]) private var areas: [Area]

    @State private var isEditing = false
    @State private var editor = MarkdownEditorController()
    @State private var showDecorate = false
    @FocusState private var titleFocused: Bool

    var body: some View {
        ScrollView {
            card
                .frame(maxWidth: 780)
                .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Dott.surface)
        .overlay(alignment: .bottom) {
            FormatBar(
                isEditing: isEditing,
                showDecorate: $showDecorate,
                decorationCount: note.decorations.count,
                onToggleEditing: toggleEditing,
                onStyle: applyLineStyle,
                onWrap: applyWrap,
                onDecorate: addDecoration
            )
            .padding(.bottom, 14)
        }
        .toolbar { toolbarContent }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear {
            if startEditing {
                isEditing = true
                titleFocused = true
            }
        }
        .onKeyPress(.escape) {
            guard isEditing else { return .ignored }
            toggleEditing()
            return .handled
        }
    }

    // MARK: Card

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            breadcrumb
                .padding(.bottom, 14)

            TextField("Title", text: titleBinding, axis: .vertical)
                .textFieldStyle(.plain)
                .font(DottFont.display(Self.titleSize))
                .foregroundStyle(Dott.ink)
                .focused($titleFocused)
                .onSubmit { beginEditing(focusBody: true) }
                .padding(.trailing, 70)

            chips
                .padding(.top, 10)
                .padding(.bottom, 22)

            if isEditing {
                bodyEditor
            } else {
                NoteBodyView(markdown: note.body, accent: areaColor) { line in
                    edit { note.body = NoteMarkdown.toggleCheck(in: note.body, line: line) }
                } onEdit: {
                    beginEditing(focusBody: true)
                }
                .padding(.trailing, Self.gutter)
            }
        }
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.top, 26)
        .padding(.bottom, 120)
        .frame(maxWidth: .infinity, minHeight: 420, alignment: .topLeading)
        .overlay {
            DecorationLayer(decorations: note.decorations) { updated in
                edit { note.decorations = updated }
            }
        }
    }

    #if os(macOS)
    private static let titleSize: CGFloat = 38
    private static let horizontalPadding: CGFloat = 48
    /// A right margin kept free of text, where stickers and ink usually go.
    static let gutter: CGFloat = 56
    #else
    private static let titleSize: CGFloat = 34
    private static let horizontalPadding: CGFloat = 24
    static let gutter: CGFloat = 20
    #endif

    private var breadcrumb: some View {
        HStack(spacing: 6) {
            if let area = note.area {
                Image(systemName: area.symbol)
                    .foregroundStyle(areaColor)
                Text(area.name)
                Text("/").foregroundStyle(Dott.inkFaint)
            }
            Text("Notes")
            Text("·").foregroundStyle(Dott.inkFaint)
            Text(editedLabel)
                .foregroundStyle(Dott.inkFaint)
        }
        .font(DottFont.label(9.5))
        .tracking(0.6)
        .textCase(.uppercase)
        .foregroundStyle(Dott.inkSoft)
    }

    private var editedLabel: String {
        let seconds = Date().timeIntervalSince(note.updatedAt)
        if seconds < 60 { return "edited just now" }
        if Calendar.current.isDateInToday(note.updatedAt) {
            return "edited " + note.updatedAt.formatted(date: .omitted, time: .shortened)
        }
        return "edited " + note.updatedAt.formatted(.relative(presentation: .named))
    }

    private var chips: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(areas) { area in
                    Button {
                        edit { note.area = area }
                    } label: {
                        Label(area.name, systemImage: note.area?.id == area.id ? "checkmark" : area.symbol)
                    }
                }
                Divider()
                Button("No List") { edit { note.area = nil } }
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(note.area == nil ? Dott.inkFaint : areaColor).frame(width: 7, height: 7)
                    Text(note.area?.name ?? "No list")
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Dott.inkFaint)
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Dott.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(Capsule().fill(Dott.shade))
                .overlay(Capsule().strokeBorder(Dott.hairline))
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("List: \(note.area?.name ?? "none")")

            if note.pinned {
                Label("Pinned", systemImage: "pin.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Dott.inkSoft)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .overlay(Capsule().strokeBorder(Dott.hairline))
            }

            if let agent = note.lastAgent {
                AgentMark(name: agent)
            }
        }
    }

    private var bodyEditor: some View {
        MarkdownTextView(text: bodyBinding, controller: editor, fontSize: NoteBodyView.bodySize, accent: areaColor) {
            toggleEditing()
        }
        .frame(minHeight: 260, alignment: .topLeading)
        .padding(.trailing, Self.gutter)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarSpacer(.flexible)
        ToolbarItemGroup(placement: .automatic) {
            Button(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin") {
                note.pinned.toggle()
            }
            .help(note.pinned ? "Unpin note" : "Pin note")

            ShareLink(item: shareText) {
                Label("Share", systemImage: "square.and.arrow.up")
            }

            Menu {
                Menu("Move to List") {
                    ForEach(areas) { area in
                        Button(area.name) { edit { note.area = area } }
                    }
                    Divider()
                    Button("No List") { edit { note.area = nil } }
                }
                if !note.decorations.isEmpty {
                    Button("Remove Decorations", systemImage: "eraser") {
                        edit { note.decorations = [] }
                    }
                }
                Divider()
                Button("Delete Note", systemImage: "trash", role: .destructive, action: onDelete)
            } label: {
                Label("More", systemImage: "ellipsis")
            }
        }
    }

    private var shareText: String {
        note.title.isEmpty ? note.body : "# \(note.title)\n\n\(note.body)"
    }

    // MARK: Editing

    private var areaColor: Color {
        note.area.map { Dott.color(named: $0.colorName) } ?? Dott.accent
    }

    /// The user changed the note: newer, and no longer the agent's.
    private func edit(_ change: () -> Void) {
        change()
        note.updatedAt = Date()
        note.lastAgent = nil
    }

    private var titleBinding: Binding<String> {
        Binding(get: { note.title }, set: { value in
            // A Return in the title moves to the body instead of adding a line.
            if value.contains("\n") {
                edit { note.title = value.replacingOccurrences(of: "\n", with: "") }
                beginEditing(focusBody: true)
            } else if value != note.title {
                edit { note.title = value }
            }
        })
    }

    private var bodyBinding: Binding<String> {
        Binding(get: { note.body }, set: { value in
            guard value != note.body else { return }
            edit { note.body = value }
        })
    }

    private func beginEditing(focusBody: Bool) {
        if !isEditing {
            withAnimation(.easeOut(duration: 0.15)) { isEditing = true }
        }
        if focusBody {
            titleFocused = false
            // After SwiftUI has let go of the title field's focus.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                editor.perform { $0.focus() }
            }
        }
    }

    private func toggleEditing() {
        if isEditing {
            titleFocused = false
            withAnimation(.easeOut(duration: 0.15)) { isEditing = false }
        } else {
            beginEditing(focusBody: true)
        }
    }

    private func applyLineStyle(_ style: MarkdownEditing.LineStyle) {
        let wasEditing = isEditing
        beginEditing(focusBody: false)
        editor.perform { editor in
            if !wasEditing { editor.focus() }
            editor.toggle(style)
        }
    }

    private func applyWrap(_ marker: String) {
        let wasEditing = isEditing
        beginEditing(focusBody: false)
        editor.perform { editor in
            if !wasEditing { editor.focus() }
            editor.wrap(marker)
        }
    }

    private func addDecoration(_ kind: Decoration.Kind, style: String, colorName: String) {
        var all = note.decorations
        guard all.count < DecorationCatalog.limit else { return }
        let spot = DecorationCatalog.placement(for: kind, existing: all)
        all.append(Decoration(kind: kind, style: style, colorName: colorName, x: spot.x, y: spot.y, rotation: spot.rotation))
        withAnimation(.spring(duration: 0.35, bounce: 0.35)) {
            edit { note.decorations = all }
        }
    }
}

// MARK: Format bar

/// The floating glass bar: edit/done, heading, checklist, bullet, bold, highlight, decorate.
private struct FormatBar: View {
    var isEditing: Bool
    @Binding var showDecorate: Bool
    var decorationCount: Int
    var onToggleEditing: () -> Void
    var onStyle: (MarkdownEditing.LineStyle) -> Void
    var onWrap: (String) -> Void
    var onDecorate: (Decoration.Kind, String, String) -> Void

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: 2) {
                    tool("Heading", systemImage: "textformat.size") { onStyle(.heading) }
                    tool("Checklist", systemImage: "checklist") { onStyle(.checklist) }
                    tool("Bullets", systemImage: "list.bullet") { onStyle(.bullet) }
                    tool("Bold", systemImage: "bold") { onWrap("**") }
                        .keyboardShortcut("b", modifiers: .command)
                    tool("Highlight", systemImage: "highlighter") { onWrap("==") }
                        .keyboardShortcut("h", modifiers: [.command, .shift])
                    Rectangle().fill(Dott.hairline).frame(width: 1, height: 18).padding(.horizontal, 4)
                    tool("Decorate", systemImage: "seal") { showDecorate.toggle() }
                        .popover(isPresented: $showDecorate, arrowEdge: .top) {
                            DecoratePicker(count: decorationCount) { kind, style, color in
                                onDecorate(kind, style, color)
                            }
                            .presentationCompactAdaptation(.popover)
                        }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .dottGlass()

                Button(action: onToggleEditing) {
                    Image(systemName: isEditing ? "checkmark" : "pencil")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isEditing ? .white : Dott.ink)
                        .frame(width: 38, height: 38)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .dottGlass(tint: isEditing ? Dott.accent : nil, interactive: true)
                .keyboardShortcut(.return, modifiers: .command)
                .help(isEditing ? "Done (⌘↩)" : "Edit (⌘↩)")
                .accessibilityLabel(isEditing ? "Done" : "Edit")
            }
        }
    }

    private func tool(_ name: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Dott.ink)
                .frame(width: 34, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }
}

#Preview("Editor — light") {
    NotesPreviewHost { notes in
        NavigationStack { NoteEditor(note: notes[0]) }
    }
}

#Preview("Editor — dark") {
    NotesPreviewHost { notes in
        NavigationStack { NoteEditor(note: notes[0]) }
    }
    .preferredColorScheme(.dark)
}
