import DottDesign
import DottModel
import SwiftData
import SwiftUI

/// Notes. Mac and iPad: a list column beside the editor. iPhone: a list that pushes the editor.
struct NotesScreen: View {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    var body: some View {
        #if os(iOS)
        if sizeClass == .compact {
            NotesPhoneList()
        } else {
            NotesSplit()
        }
        #else
        NotesSplit()
        #endif
    }
}

// MARK: Shared behaviour

/// Creating, filtering and deleting notes, shared by both layouts.
@MainActor
enum NotesActions {
    static func newNote(in context: ModelContext, area: Area? = nil) -> Note {
        let note = Note(title: "", area: area)
        context.insert(note)
        return note
    }

    /// Pinned first, then most recently edited.
    static func sorted(_ notes: [Note]) -> [Note] {
        notes.filter(\.pinned) + notes.filter { !$0.pinned }
    }

    static func filter(_ notes: [Note], query: String) -> [Note] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return notes }
        return notes.filter {
            $0.title.localizedStandardContains(q) || $0.body.localizedStandardContains(q) || ($0.area?.name.localizedStandardContains(q) ?? false)
        }
    }

    /// "10:58" today, "Yesterday", "Mon" this week, "Nov 18" before that.
    static func shortDate(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if cal.isDateInYesterday(date) { return String(localized: "Yesterday") }
        if let days = cal.dateComponents([.day], from: date, to: Date()).day, days < 7 {
            return date.formatted(.dateTime.weekday(.abbreviated))
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

// MARK: Mac & iPad

private struct NotesSplit: View {
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    @Query(sort: \Note.updatedAt, order: .reverse) private var allNotes: [Note]
    @State private var query = ""
    @State private var freshNoteID: UUID?

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            NotesListColumn(notes: visible, query: $query, selection: $model.selectedNoteID, onNew: newNote, onDelete: delete)
                .frame(width: 300)
                .background(Dott.canvas)

            Rectangle().fill(Dott.hairline).frame(width: 1).ignoresSafeArea()

            Group {
                if let note = selected {
                    NoteEditor(note: note, onDelete: { delete(note) }, startEditing: note.id == freshNoteID)
                        .id(note.id)
                } else {
                    emptyState
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Dott.surface)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button("New Note", systemImage: "square.and.pencil", action: newNote)
                    .keyboardShortcut("n", modifiers: .command)
                    .help("New Note (⌘N)")
            }
        }
        .onAppear {
            if selected == nil { model.selectedNoteID = visible.first?.id }
        }
        .onChange(of: model.selectedNoteID) { old, _ in
            // Moving away from a brand-new note that was never written in drops it.
            if let old, let note = allNotes.first(where: { $0.id == old }),
               note.title.isEmpty, note.body.isEmpty, note.decorations.isEmpty {
                context.delete(note)
            }
        }
    }

    private var visible: [Note] {
        NotesActions.sorted(NotesActions.filter(allNotes, query: query))
    }

    private var selected: Note? {
        model.selectedNoteID.flatMap { id in allNotes.first { $0.id == id } }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Text(allNotes.isEmpty ? "No notes yet" : "No note selected")
                .font(DottFont.display(30))
                .foregroundStyle(Dott.ink)
            Scribble("start one ↓", color: Dott.accent, size: 22, angle: -4)
            Button("New Note", systemImage: "square.and.pencil", action: newNote)
                .buttonStyle(.glassProminent)
        }
    }

    private func newNote() {
        query = ""
        let note = NotesActions.newNote(in: context)
        freshNoteID = note.id
        model.selectedNoteID = note.id
    }

    private func delete(_ note: Note) {
        if model.selectedNoteID == note.id {
            let list = visible
            let i = list.firstIndex { $0.id == note.id } ?? 0
            let next = list.indices.contains(i + 1) ? list[i + 1] : (i > 0 ? list[i - 1] : nil)
            model.selectedNoteID = next?.id
        }
        context.delete(note)
    }
}

/// The column of notes: title, search in glass, Pinned and Notes sections.
private struct NotesListColumn: View {
    var notes: [Note]
    @Binding var query: String
    @Binding var selection: UUID?
    var onNew: () -> Void
    var onDelete: (Note) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Notes").font(DottFont.display(30))
                Text("\(notes.count)")
                    .font(DottFont.mono(11))
                    .foregroundStyle(Dott.inkFaint)
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)

            NotesSearchField(text: $query)
                .padding(.horizontal, 14)

            List(selection: $selection) {
                let pinned = notes.filter(\.pinned)
                let others = notes.filter { !$0.pinned }
                if !pinned.isEmpty {
                    Section { rows(pinned) } header: { SectionLabel("Pinned") }
                }
                if !others.isEmpty {
                    Section { rows(others) } header: { SectionLabel(pinned.isEmpty ? "All notes" : "Notes") }
                }
                if notes.isEmpty && !query.isEmpty {
                    Text("Nothing matches “\(query)”")
                        .font(.callout)
                        .foregroundStyle(Dott.inkSoft)
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            #if os(macOS)
            .onDeleteCommand {
                if let id = selection, let note = notes.first(where: { $0.id == id }) { onDelete(note) }
            }
            #endif
            .onKeyPress(keys: [.delete]) { press in
                guard press.modifiers.contains(.command), let id = selection,
                      let note = notes.first(where: { $0.id == id }) else { return .ignored }
                onDelete(note)
                return .handled
            }
        }
    }

    private func rows(_ notes: [Note]) -> some View {
        ForEach(notes) { note in
            NoteListRow(note: note)
                .tag(note.id)
                .contextMenu { NoteContextMenu(note: note, onDelete: { onDelete(note) }) }
                .swipeActions(edge: .trailing) {
                    Button("Delete", systemImage: "trash", role: .destructive) { onDelete(note) }
                }
                .swipeActions(edge: .leading) {
                    Button(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin") { note.pinned.toggle() }
                        .tint(Dott.accent)
                }
        }
    }
}

// MARK: iPhone

private struct NoteRoute: Hashable {
    var id: UUID
    var isNew = false
}

private struct NotesPhoneList: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Note.updatedAt, order: .reverse) private var allNotes: [Note]
    @State private var query = ""
    @State private var pushed: NoteRoute?

    var body: some View {
        let notes = NotesActions.sorted(NotesActions.filter(allNotes, query: query))
        let pinned = notes.filter(\.pinned)
        let others = notes.filter { !$0.pinned }
        List {
            if !pinned.isEmpty {
                Section { rows(pinned) } header: { SectionLabel("Pinned") }
            }
            Section { rows(others) } header: { if !pinned.isEmpty { SectionLabel("Notes") } }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Dott.surface)
        .overlay {
            if allNotes.isEmpty {
                ContentUnavailableView("No Notes", systemImage: "doc.text", description: Text("Tap the pencil to start one."))
            }
        }
        .navigationTitle("Notes")
        .searchable(text: $query, prompt: "Search notes")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Note", systemImage: "square.and.pencil") {
                    let note = NotesActions.newNote(in: context)
                    pushed = NoteRoute(id: note.id, isNew: true)
                }
            }
        }
        .navigationDestination(item: $pushed) { route in destination(route) }
        .navigationDestination(for: NoteRoute.self) { route in destination(route) }
    }

    private func rows(_ notes: [Note]) -> some View {
        ForEach(notes) { note in
            NavigationLink(value: NoteRoute(id: note.id)) {
                NoteListRow(note: note)
            }
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(Dott.hairline)
            .contextMenu { NoteContextMenu(note: note, onDelete: { context.delete(note) }) }
            .swipeActions(edge: .trailing) {
                Button("Delete", systemImage: "trash", role: .destructive) { context.delete(note) }
            }
            .swipeActions(edge: .leading) {
                Button(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin") { note.pinned.toggle() }
                    .tint(Dott.accent)
            }
        }
    }

    @ViewBuilder
    private func destination(_ route: NoteRoute) -> some View {
        if let note = allNotes.first(where: { $0.id == route.id }) {
            PhoneNoteEditor(note: note, startEditing: route.isNew)
        }
    }
}

/// The editor pushed on iPhone: pops itself before deleting its note.
private struct PhoneNoteEditor: View {
    var note: Note
    var startEditing: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    var body: some View {
        NoteEditor(note: note, onDelete: deleteAndClose, startEditing: startEditing)
            .onDisappear {
                // Leaving a brand-new note untouched doesn't keep an empty note around.
                if note.modelContext != nil, note.title.isEmpty, note.body.isEmpty, note.decorations.isEmpty {
                    context.delete(note)
                }
            }
    }

    private func deleteAndClose() {
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            context.delete(note)
        }
    }
}

// MARK: Pieces

/// A note in the list: title, first line, date, list dot and an agent mark.
struct NoteListRow: View {
    var note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(note.title.isEmpty ? "New Note" : note.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(note.title.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let agent = note.lastAgent {
                    AgentMark(name: agent)
                }
            }
            let snippet = NoteMarkdown.snippet(note.body)
            Text(snippet.isEmpty ? "No additional text" : snippet)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)
            HStack(spacing: 6) {
                Text(NotesActions.shortDate(note.updatedAt))
                    .monospacedDigit()
                if let area = note.area {
                    Circle()
                        .fill(Dott.color(named: area.colorName))
                        .frame(width: 6, height: 6)
                    Text(area.name)
                }
                if note.pinned {
                    Image(systemName: "pin.fill").font(.system(size: 8))
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.tertiary)
            .padding(.top, 1)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }
}

/// Pin, move to a list, delete.
struct NoteContextMenu: View {
    var note: Note
    var onDelete: () -> Void
    @Query(sort: [SortDescriptor(\Area.order), SortDescriptor(\Area.name)]) private var areas: [Area]

    var body: some View {
        Button(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin") { note.pinned.toggle() }
        Menu("Move to List") {
            ForEach(areas) { area in
                Button(area.name) { note.area = area; note.updatedAt = Date(); note.lastAgent = nil }
            }
            Divider()
            Button("No List") { note.area = nil }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
    }
}

/// "PINNED", "NOTES": small expanded caps.
struct SectionLabel: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(DottFont.label(9.5))
            .tracking(0.8)
            .foregroundStyle(Dott.inkSoft)
    }
}

/// A search field floating in glass.
private struct NotesSearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Dott.inkSoft)
            TextField("Search notes", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
                .onKeyPress(.escape) {
                    text = ""
                    focused = false
                    return .handled
                }
            if !text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(Dott.inkFaint)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .dottGlass()
    }
}

// MARK: Previews

/// An in-memory store with the sample data, for previews.
struct NotesPreviewHost<Content: View>: View {
    let container: ModelContainer
    let content: ([Note]) -> Content

    init(@ViewBuilder content: @escaping ([Note]) -> Content) {
        let container = try! DottStore.makeContainer(.inMemory)
        SampleData.seed(container.mainContext)
        if let note = try? DottStore.notes(in: container.mainContext).first {
            note.decorations = [
                Decoration(kind: .washi, style: "stripes", colorName: "cobalt", x: 0.86, y: 0.015, rotation: 4),
                Decoration(kind: .sticker, style: "airplane", colorName: "cobalt", x: 0.92, y: 0.42, rotation: -10),
                Decoration(kind: .ink, style: "note:here!", colorName: "cobalt", x: 0.86, y: 0.6, rotation: -4),
            ]
        }
        self.container = container
        self.content = content
    }

    var body: some View {
        let notes = (try? DottStore.notes(in: container.mainContext)) ?? []
        content(notes)
            .modelContainer(container)
            .environment(AppModel())
            .tint(Dott.accent)
    }
}

#Preview("Notes — light") {
    NotesPreviewHost { _ in NotesScreen() }
        .frame(minWidth: 1000, minHeight: 700)
}

#Preview("Notes — dark") {
    NotesPreviewHost { _ in NotesScreen() }
        .frame(minWidth: 1000, minHeight: 700)
        .preferredColorScheme(.dark)
}
