import DottDesign
import DottModel
import SwiftData
import SwiftUI

/// Mac and iPad: the rail beside the week. The selected day's open to-dos and
/// the inbox, ready to drag onto the grid; dropping a block here un-times it.
struct PlanningRail: View {
    var day: Date
    /// Todos planned on `day`.
    var todos: [Todo]

    @Environment(\.modelContext) private var context
    @Query(filter: Self.inboxFilter, sort: \Todo.order) private var inbox: [Todo]
    private static let inboxFilter = #Predicate<Todo> { todo in
        todo.day == nil && todo.isDone == false
    }
    @State private var isTargeted = false

    var body: some View {
        let toPlan = todos.filter { !$0.isDone && $0.start == nil }
        let scheduled = todos.filter { !$0.isDone && $0.start != nil }.sorted { ($0.start ?? .now) < ($1.start ?? .now) }
        let done = todos.filter(\.isDone)

        VStack(alignment: .leading, spacing: 0) {
            header(done: done.count)
                .padding(.horizontal, 18)
                .padding(.top, 18)
                .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    section("To plan", count: toPlan.count) {
                        if toPlan.isEmpty {
                            emptyLine("Nothing waiting for a time")
                        } else {
                            ForEach(toPlan) { RailTodoRow(todo: $0) }
                            Scribble("← drag onto the week", color: Dott.accent, size: 16, angle: -2)
                                .padding(.leading, 30)
                                .padding(.top, 2)
                        }
                        QuickAddField(placeholder: "Add a to-do…") { title in
                            withAnimation(.snappy) { _ = Planner.add(title, day: day, in: context) }
                        }
                        .padding(.horizontal, 8)
                    }
                    if !scheduled.isEmpty {
                        section("On the calendar", count: scheduled.count) {
                            ForEach(scheduled) { RailTodoRow(todo: $0) }
                        }
                    }
                    if !inbox.isEmpty {
                        section("Inbox", count: inbox.count) {
                            ForEach(inbox) { RailTodoRow(todo: $0) }
                        }
                    }
                    if !done.isEmpty {
                        section("Done", count: done.count) {
                            ForEach(done) { RailTodoRow(todo: $0) }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 18)
            }
            .scrollIndicators(.never)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .dottCard(cornerRadius: 18)
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Dott.accent.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            }
        }
        .dropDestination(for: TodoDrag.self) { items, _ in
            for item in items { Planner.plan(id: item.id, on: day, in: context) }
        }
        .onDropHover { isTargeted = $0 != nil }
    }

    private func header(done: Int) -> some View {
        let today = CalMath.isToday(day)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(today ? "Today" : day.formatted(.dateTime.weekday(.wide)))
                    .font(DottFont.display(30))
                    .foregroundStyle(Dott.ink)
                    .modifier(TodayUnderline(active: today))
                Spacer()
                if !todos.isEmpty {
                    Text("\(done) of \(todos.count) done")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(Dott.inkSoft)
                }
            }
            Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(.system(size: 12))
                .foregroundStyle(Dott.inkSoft)
                .padding(.top, today ? 4 : 0)
        }
    }

    private func section<Content: View>(_ title: String, count: Int, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                TagLabel(title)
                if count > 0 {
                    Text("\(count)").font(.system(size: 10, weight: .semibold).monospacedDigit()).foregroundStyle(Dott.inkFaint)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
            content()
        }
    }

    private func emptyLine(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Dott.inkFaint)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
    }
}

private struct TodayUnderline: ViewModifier {
    var active: Bool
    func body(content: Content) -> some View {
        if active { content.inkUnderlined(Dott.accent, lineWidth: 1.8, seed: 3) } else { content }
    }
}

/// A compact, draggable todo row (the whole row is the handle).
struct RailTodoRow: View {
    @Bindable var todo: Todo
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            TodoCheckbox(isOn: Binding(
                get: { todo.isDone },
                set: { todo.setDone($0); todo.lastAgent = nil }
            ), color: todo.tint, size: 17)
            Text(todo.title.isEmpty ? "To-do" : todo.title)
                .font(.system(size: 13))
                .strikethrough(todo.isDone, color: Dott.inkFaint)
                .foregroundStyle(todo.isDone ? Dott.inkFaint : Dott.ink)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let agent = todo.lastAgent {
                AgentMark(name: agent)
            }
            if let start = todo.start {
                Text(CalMath.time(start))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Dott.inkSoft)
            } else if let area = todo.area {
                Circle().fill(Dott.color(named: area.colorName)).frame(width: 6, height: 6)
                    .help(area.name)
            }
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Dott.inkFaint)
                .opacity(hovering && !todo.isDone ? 1 : 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(hovering ? Dott.shade : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 9))
        .onHover { hovering = $0 }
        .draggable(TodoDrag(id: todo.id)) { TodoDragChip(title: todo.title, tint: todo.tint) }
        .contextMenu { TodoBlockMenu(todo: todo) }
    }
}
