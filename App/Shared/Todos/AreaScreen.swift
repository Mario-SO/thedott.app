import DottDesign
import DottModel
import SwiftData
import SwiftUI

/// A list's todos and notes, or the Inbox when `areaID` is nil.
///
/// A serif title in the list's colour and symbol, a quick-add field, the open
/// todos grouped Today / upcoming days / Someday (drag to reorder), the done
/// ones folded away, and the list's notes as small cards at the bottom.
struct AreaScreen: View {
    var areaID: UUID?

    @Query(sort: [SortDescriptor(\Area.order), SortDescriptor(\Area.name)]) private var areas: [Area]

    var body: some View {
        if let areaID {
            if let area = areas.first(where: { $0.id == areaID }) {
                AreaContent(area: area)
            } else {
                ContentUnavailableView("List Not Found", systemImage: "list.bullet", description: Text("It may have been deleted on another device."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Dott.surface)
            }
        } else {
            AreaContent(area: nil)
        }
    }
}

/// A run of todos under one header.
private struct TodoGroup: Identifiable {
    enum Kind: Hashable { case inbox, today, day(Date), someday }
    var kind: Kind
    var todos: [Todo]
    var id: Kind { kind }
}

private struct AreaContent: View {
    /// nil = Inbox.
    var area: Area?

    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @Query(sort: [SortDescriptor(\Todo.order), SortDescriptor(\Todo.createdAt)]) private var allTodos: [Todo]
    @Query(sort: \Note.updatedAt, order: .reverse) private var allNotes: [Note]

    @State private var selection = Set<UUID>()
    @State private var showDone = false
    @State private var width: CGFloat = 800
    @State private var pushedNoteID: UUID?

    private var isInbox: Bool { area == nil }
    private var color: Color { area.map { Dott.color(named: $0.colorName) } ?? Dott.accent }

    var body: some View {
        let groups = self.groups
        let done = self.done
        List(selection: $selection) {
            AreaHeader(area: area, openCount: groups.reduce(0) { $0 + $1.todos.count }, doneCount: done.count, noteCount: notes.count)
                .padding(.top, 18)
                .padding(.bottom, 8)
                .rowStyle(inset: inset, separator: false)

            QuickAddField(placeholder: isInbox ? "Add to Inbox…" : "Add to \(area?.name ?? "list")…", onSubmit: add)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(Dott.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Dott.hairline))
                .padding(.top, 10)
                .padding(.bottom, 6)
                .rowStyle(inset: inset, separator: false)

            if groups.isEmpty {
                Scribble(done.isEmpty ? "nothing here yet — add one ↑" : "all clear ✓", color: color, size: 20, angle: -2)
                    .padding(.vertical, 18)
                    .rowStyle(inset: inset, separator: false)
            }

            ForEach(groups) { group in
                if group.kind != .inbox {
                    groupHeader(group)
                        .rowStyle(inset: inset, separator: false)
                }
                ForEach(group.todos) { todo in
                    TodoRow(todo: todo, showsArea: isInbox, showsTime: true)
                        .tag(todo.id)
                        .rowStyle(inset: inset, separator: true)
                }
                .onMove { from, to in move(group.todos, from: from, to: to) }
                .onDelete { offsets in offsets.map { group.todos[$0] }.forEach(context.delete) }
            }

            if !done.isEmpty {
                doneHeader(done.count)
                    .rowStyle(inset: inset, separator: false)
                if showDone {
                    ForEach(done) { todo in
                        TodoRow(todo: todo, showsArea: isInbox, showsTime: false)
                            .tag(todo.id)
                            .rowStyle(inset: inset, separator: true)
                    }
                    .onDelete { offsets in offsets.map { done[$0] }.forEach(context.delete) }
                }
            }

            if let area {
                notesSection(area)
                    .rowStyle(inset: inset, separator: false)
            }

            Color.clear.frame(height: 40)
                .rowStyle(inset: inset, separator: false)
        }
        #if os(macOS)
        .listStyle(.sidebar) // soft rounded selection instead of a full-width band
        #else
        .listStyle(.plain)
        #endif
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 1)
        .background(Dott.surface)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        #if os(macOS)
        .onDeleteCommand(perform: deleteSelection)
        #endif
        .onKeyPress(keys: [.delete]) { press in
            guard press.modifiers.contains(.command), !selection.isEmpty else { return .ignored }
            deleteSelection()
            return .handled
        }
        .navigationTitle(area?.name ?? "Inbox")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { Text("") }
        }
        .navigationDestination(item: $pushedNoteID) { id in
            if let note = allNotes.first(where: { $0.id == id }) {
                NoteEditor(note: note, onDelete: {
                    pushedNoteID = nil
                    context.delete(note)
                })
            }
        }
        #endif
    }

    /// Centres a readable column on wide windows.
    private var inset: CGFloat { max(20, (width - 720) / 2) }

    // MARK: Data

    private var mine: [Todo] {
        if let area {
            return allTodos.filter { $0.area?.id == area.id }
        }
        return allTodos.filter { $0.day == nil }
    }

    private var groups: [TodoGroup] {
        let open = mine.filter { !$0.isDone }
        if isInbox {
            return open.isEmpty ? [] : [TodoGroup(kind: .inbox, todos: open)]
        }
        let today = Calendar.current.startOfDay(for: Date())
        var result: [TodoGroup] = []
        let due = open.filter { ($0.day.map { $0 <= today }) ?? false }
        if !due.isEmpty { result.append(TodoGroup(kind: .today, todos: due)) }
        let upcoming = Dictionary(grouping: open.filter { ($0.day.map { $0 > today }) ?? false }) { $0.day! }
        for day in upcoming.keys.sorted() {
            result.append(TodoGroup(kind: .day(day), todos: upcoming[day]!))
        }
        let someday = open.filter { $0.day == nil }
        if !someday.isEmpty { result.append(TodoGroup(kind: .someday, todos: someday)) }
        return result
    }

    private var done: [Todo] {
        mine.filter(\.isDone).sorted { ($0.doneAt ?? .distantPast) > ($1.doneAt ?? .distantPast) }
    }

    private var notes: [Note] {
        guard let area else { return [] }
        return NotesActions.sorted(allNotes.filter { $0.area?.id == area.id })
    }

    // MARK: Actions

    private func add(_ title: String) {
        let todo = Todo(title: title, area: area)
        todo.order = (mine.map(\.order).min() ?? 1) - 1 // new ones go on top
        context.insert(todo)
    }

    /// Reorders within a group, reusing the group's existing order values.
    private func move(_ todos: [Todo], from: IndexSet, to: Int) {
        var reordered = todos
        reordered.move(fromOffsets: from, toOffset: to)
        var orders = todos.map(\.order).sorted()
        if Set(orders).count != orders.count {
            let base = orders.first ?? 0
            orders = reordered.indices.map { base + Double($0) }
        }
        for (todo, order) in zip(reordered, orders) {
            todo.order = order
            todo.updatedAt = Date()
        }
    }

    private func deleteSelection() {
        for todo in allTodos where selection.contains(todo.id) { context.delete(todo) }
        selection.removeAll()
    }

    // MARK: Headers

    private func groupHeader(_ group: TodoGroup) -> some View {
        let title: String
        var tint = Dott.inkSoft
        switch group.kind {
        case .inbox: title = ""
        case .today:
            title = "Today"
            tint = color
        case .day(let day):
            title = Calendar.current.isDateInTomorrow(day)
                ? "Tomorrow · " + day.formatted(.dateTime.weekday(.abbreviated).day())
                : day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        case .someday: title = "Someday"
        }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title.uppercased())
                .font(DottFont.label(9.5))
                .tracking(0.9)
                .foregroundStyle(tint)
            Text("\(group.todos.count)")
                .font(DottFont.mono(10))
                .foregroundStyle(Dott.inkFaint)
            Spacer()
        }
        .padding(.top, 18)
        .padding(.bottom, 2)
        .accessibilityAddTraits(.isHeader)
    }

    private func doneHeader(_ count: Int) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.25)) { showDone.toggle() }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(count) done")
                    .font(DottFont.label(9.5))
                    .tracking(0.9)
                    .textCase(.uppercase)
                    .foregroundStyle(Dott.inkSoft)
                Scribble("nice!", color: Dott.green, size: 17, angle: -5)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Dott.inkFaint)
                    .rotationEffect(.degrees(showDone ? 90 : 0))
            }
            .padding(.top, 22)
            .padding(.bottom, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(count) done, \(showDone ? "expanded" : "collapsed")")
    }

    // MARK: Notes

    private func notesSection(_ area: Area) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("NOTES")
                    .font(DottFont.label(9.5))
                    .tracking(0.9)
                    .foregroundStyle(Dott.inkSoft)
                Text("\(notes.count)")
                    .font(DottFont.mono(10))
                    .foregroundStyle(Dott.inkFaint)
                Spacer()
                Button {
                    open(NotesActions.newNote(in: context, area: area))
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                        Text("New Note")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(color)
                }
                .buttonStyle(.plain)
            }
            if notes.isEmpty {
                Text("No notes in \(area.name) yet.")
                    .font(.callout)
                    .foregroundStyle(Dott.inkFaint)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], alignment: .leading, spacing: 12) {
                    ForEach(notes) { note in
                        Button { open(note) } label: { AreaNoteCard(note: note) }
                            .buttonStyle(CardPressStyle())
                            .contextMenu { NoteContextMenu(note: note, onDelete: { context.delete(note) }) }
                    }
                }
            }
        }
        .padding(.top, 30)
        .padding(.bottom, 24) // room for the cards' shadows
    }

    private func open(_ note: Note) {
        #if os(iOS)
        if sizeClass == .compact {
            pushedNoteID = note.id
            return
        }
        #endif
        model.selectedNoteID = note.id
        model.section = .notes
    }
}

// MARK: Header

/// Serif title with the list's symbol and colour; name, colour and symbol are editable.
private struct AreaHeader: View {
    var area: Area?
    var openCount: Int
    var doneCount: Int
    var noteCount: Int

    @State private var showStyle = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 14) {
                symbolButton
                if let area {
                    @Bindable var area = area
                    TextField("List name", text: $area.name)
                        .textFieldStyle(.plain)
                        .font(DottFont.display(42))
                        .foregroundStyle(Dott.ink)
                } else {
                    Text("Inbox")
                        .font(DottFont.display(42))
                        .foregroundStyle(Dott.ink)
                }
            }
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(Dott.inkSoft)
                .padding(.leading, 2)
        }
    }

    private var color: Color { area.map { Dott.color(named: $0.colorName) } ?? Dott.accent }

    private var subtitle: String {
        var parts = ["\(openCount) open"]
        if doneCount > 0 { parts.append("\(doneCount) done") }
        if area != nil { parts.append(noteCount == 1 ? "1 note" : "\(noteCount) notes") }
        if area == nil { parts.append("todos without a day") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var symbolButton: some View {
        let tile = Image(systemName: area?.symbol ?? "tray")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 46, height: 46)
            .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(color.opacity(0.25)))

        if let area {
            Button { showStyle.toggle() } label: { tile }
                .buttonStyle(.plain)
                .help("Change colour and symbol")
                .accessibilityLabel("List colour and symbol")
                .popover(isPresented: $showStyle, arrowEdge: .bottom) {
                    AreaStylePicker(area: area)
                        .presentationCompactAdaptation(.popover)
                }
        } else {
            tile
        }
    }
}

/// Colour from the palette and a small curated set of symbols.
private struct AreaStylePicker: View {
    @Bindable var area: Area

    static let symbols = [
        "list.bullet", "briefcase", "house", "airplane", "heart", "book",
        "cart", "star", "leaf", "figure.run", "graduationcap", "gift",
        "paintbrush", "music.note", "fork.knife", "sparkles",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionLabel("Colour")
            HStack(spacing: 10) {
                ForEach(Dott.paletteNames, id: \.self) { name in
                    Button { area.colorName = name } label: {
                        Circle()
                            .fill(Dott.color(named: name))
                            .frame(width: 22, height: 22)
                            .padding(3)
                            .overlay(Circle().strokeBorder(area.colorName == name ? Dott.ink.opacity(0.6) : .clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name.capitalized)
                    .accessibilityAddTraits(area.colorName == name ? .isSelected : [])
                }
            }
            SectionLabel("Symbol")
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 6), count: 6), spacing: 6) {
                ForEach(Self.symbols, id: \.self) { symbol in
                    let selected = area.symbol == symbol
                    Button { area.symbol = symbol } label: {
                        Image(systemName: symbol)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(selected ? .white : Dott.ink)
                            .frame(width: 36, height: 36)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(selected ? AnyShapeStyle(Dott.color(named: area.colorName)) : AnyShapeStyle(Dott.shade))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(symbol)
                }
            }
        }
        .padding(18)
    }
}

// MARK: Note cards

/// A small card for one of the list's notes.
private struct AreaNoteCard: View {
    var note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(note.title.isEmpty ? "New Note" : note.title)
                .font(DottFont.display(18))
                .foregroundStyle(Dott.ink)
                .lineLimit(1)
            Text(NoteMarkdown.snippet(note.body))
                .font(.system(size: 12))
                .foregroundStyle(Dott.inkSoft)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Text(NotesActions.shortDate(note.updatedAt))
                if note.pinned { Image(systemName: "pin.fill").font(.system(size: 8)) }
                Spacer()
                if let agent = note.lastAgent { AgentMark(name: agent) }
            }
            .font(.system(size: 10.5))
            .foregroundStyle(Dott.inkFaint)
        }
        .padding(14)
        .frame(height: 124, alignment: .topLeading)
        .dottCard(cornerRadius: 12)
        .overlay(alignment: .topTrailing) {
            // The note's own washi tape, if the user put one on it.
            if let tape = note.decorations.first(where: { $0.kind == .washi }) {
                WashiTape(Dott.color(named: tape.colorName), pattern: WashiPattern(rawValue: tape.style) ?? .stripes, width: 46, height: 14)
                    .rotationEffect(.degrees(tape.rotation))
                    .offset(x: -14, y: -6)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 12))
    }
}

private struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(duration: 0.2, bounce: 0.3), value: configuration.isPressed)
    }
}

// MARK: Row style

private extension View {
    /// Clear background, the column inset, and a hairline under todo rows (drawn
    /// here so it stays inside the readable column).
    func rowStyle(inset: CGFloat, separator: Bool) -> some View {
        self
            .overlay(alignment: .bottom) {
                if separator {
                    Rectangle().fill(Dott.hairline).frame(height: 1).padding(.leading, 30)
                }
            }
            .listRowInsets(EdgeInsets(top: 0, leading: inset, bottom: 0, trailing: inset))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

// MARK: Previews

#Preview("Work — light") {
    NotesPreviewHost { _ in
        AreaPreview(name: "Lisbon")
    }
    .frame(minWidth: 800, minHeight: 800)
}

#Preview("Inbox — dark") {
    NotesPreviewHost { _ in
        NavigationStack { AreaScreen(areaID: nil) }
    }
    .frame(minWidth: 800, minHeight: 700)
    .preferredColorScheme(.dark)
}

private struct AreaPreview: View {
    var name: String
    @Query private var areas: [Area]
    var body: some View {
        NavigationStack { AreaScreen(areaID: areas.first { $0.name == name }?.id) }
    }
}
