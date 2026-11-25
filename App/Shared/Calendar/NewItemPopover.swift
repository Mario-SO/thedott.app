import DottDesign
import DottModel
import SwiftUI

/// Clicking an empty slot: name a to-do (or, with calendar access, an event) there.
struct NewItemPopover: View {
    enum Kind: String, CaseIterable, Identifiable {
        case todo = "To-do"
        case event = "Event"
        var id: String { rawValue }
    }

    var start: Date
    var canCreateEvent: Bool
    var onCreate: (String, Kind) -> Void
    var onCancel: () -> Void

    @State private var title = ""
    @State private var kind: Kind = .todo
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TagLabel(whenText, color: Dott.accent)
            TextField(kind == .todo ? "New to-do" : "New event", text: $title)
                .textFieldStyle(.plain)
                .font(.system(size: 16, weight: .medium))
                .focused($focused)
                .onSubmit(submit)
            if canCreateEvent {
                Picker("Kind", selection: $kind) {
                    ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            HStack {
                Button("Cancel", role: .cancel, action: onCancel)
                    .buttonStyle(.glass)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Add", action: submit)
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 280)
        .onAppear { focused = true }
        .presentationCompactAdaptation(.popover)
    }

    private var trimmed: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var whenText: String {
        let minutes = kind == .todo ? Planner.defaultMinutes : 60
        let day = start.formatted(.dateTime.weekday(.abbreviated).day())
        return "\(day) · \(CalMath.range(start, start.addingTimeInterval(Double(minutes) * 60)))"
    }

    private func submit() {
        guard !trimmed.isEmpty else { return }
        onCreate(trimmed, kind)
    }
}
