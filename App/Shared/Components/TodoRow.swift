import DottDesign
import DottModel
import SwiftData
import SwiftUI

/// One todo: the embossed checkbox, an editable title, its time and list, and
/// a small mark when an agent created or last changed it.
struct TodoRow: View {
    @Bindable var todo: Todo
    var showsArea: Bool = true
    var showsTime: Bool = true
    @Environment(\.modelContext) private var context
    @FocusState private var editing: Bool

    var body: some View {
        HStack(spacing: 10) {
            TodoCheckbox(isOn: Binding(
                get: { todo.isDone },
                set: { todo.setDone($0); todo.lastAgent = nil }
            ), color: areaColor)

            TextField("To-do", text: Binding(
                get: { todo.title },
                set: { value in
                    guard value != todo.title else { return }
                    todo.title = value; todo.updatedAt = Date(); todo.lastAgent = nil
                }
            ), axis: .vertical)
                .textFieldStyle(.plain)
                .focused($editing)
                .strikethrough(todo.isDone, color: Dott.inkFaint)
                .foregroundStyle(todo.isDone ? Dott.inkFaint : Dott.ink)
                .onSubmit { editing = false }

            Spacer(minLength: 4)

            if let agent = todo.lastAgent {
                AgentMark(name: agent)
            }
            if showsTime, let start = todo.start {
                Text(start, format: .dateTime.hour().minute())
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Dott.inkSoft)
            }
            if showsArea, let area = todo.area {
                TagLabel(area.name, color: Dott.color(named: area.colorName))
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .contextMenu {
            Button(todo.isDone ? "Mark as Not Done" : "Mark as Done") { todo.setDone(!todo.isDone) }
            Button("Move to Today") { todo.day = Calendar.current.startOfDay(for: Date()) }
            Button("Move to Inbox") { todo.day = nil; todo.start = nil }
            Divider()
            Button("Delete", role: .destructive) { context.delete(todo) }
        }
    }

    private var areaColor: Color {
        todo.area.map { Dott.color(named: $0.colorName) } ?? Dott.accent
    }
}

/// "Claude" / "Codex" in a small tinted capsule: this item was touched by an agent.
struct AgentMark: View {
    var name: String

    var body: some View {
        Label(shortName, systemImage: "sparkle")
            .labelStyle(.titleAndIcon)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Dott.accent)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Dott.accent.opacity(0.12), in: Capsule())
            .help("Changed by \(name)")
    }

    private var shortName: String {
        let lower = name.lowercased()
        if lower.contains("claude") { return "Claude" }
        if lower.contains("codex") || lower.contains("openai") { return "Codex" }
        return name
    }
}

/// A one-line field that adds a todo on Return.
struct QuickAddField: View {
    var placeholder: String = "Add a to-do…"
    var onSubmit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(focused ? Dott.accent : Dott.inkFaint)
                .frame(width: 20)
            // An explicit faint prompt: some list styles otherwise draw it in full ink.
            TextField(text: $text, prompt: Text(placeholder).foregroundStyle(Dott.inkFaint)) {
                Text(placeholder)
            }
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit {
                    let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !title.isEmpty else { return }
                    onSubmit(title)
                    text = ""
                    focused = true
                }
        }
        .padding(.vertical, 6)
    }
}
