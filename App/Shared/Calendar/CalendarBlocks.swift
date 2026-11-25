import DottDesign
import DottModel
import SwiftData
import SwiftUI

// The pieces the grid, the month and Today are built from.

/// A timed event on the grid: tinted card stock with a colour edge.
struct GridEventBlock: View {
    var event: DayEvent
    var height: CGFloat
    var width: CGFloat = .infinity
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ink = event.color.inked(scheme)
        let compact = height < 34
        Group {
            if compact {
                HStack(spacing: 4) {
                    Text(event.title).font(.system(size: 11, weight: .semibold))
                    Text(CalMath.time(event.start)).font(.system(size: 10).monospacedDigit()).opacity(0.75)
                }
                .lineLimit(1)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(event.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(height >= 50 && width >= 80 ? 2 : 1)
                    Text(subtitle)
                        .font(.system(size: 10.5).monospacedDigit())
                        .opacity(0.78)
                        .lineLimit(1)
                }
            }
        }
        .foregroundStyle(ink)
        .eventCard(event.color, compact: compact)
        .contentShape(RoundedRectangle(cornerRadius: Dott.cardRadius - 2))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(event.title), \(CalMath.range(event.start, event.end))")
    }

    private var subtitle: String {
        let range = CalMath.range(event.start, event.end)
        guard let location = event.location, !location.isEmpty else { return range }
        return "\(range) · \(location)"
    }
}

/// A scheduled todo on the grid: a dashed outline in its list's colour, with a checkbox.
struct GridTodoBlock: View {
    @Bindable var todo: Todo
    var height: CGFloat
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let tint = todo.tint
        HStack(alignment: .top, spacing: 6) {
            TodoCheckbox(isOn: Binding(
                get: { todo.isDone },
                set: { todo.setDone($0); todo.lastAgent = nil }
            ), color: tint, size: 13)
            .padding(.top, height < 30 ? 0 : 1)

            VStack(alignment: .leading, spacing: 1) {
                Text(todo.title.isEmpty ? "To-do" : todo.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .strikethrough(todo.isDone, color: Dott.inkFaint)
                    .foregroundStyle(todo.isDone ? Dott.inkFaint : Dott.ink)
                    .lineLimit(height > 48 ? 2 : 1)
                if height >= 40, let start = todo.start {
                    Text(detail(start))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(tint.inked(scheme).opacity(0.8))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, height < 30 ? 3 : 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Dott.surface.opacity(0.92)))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(tint.opacity(todo.isDone ? 0.35 : 0.75), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
        )
        .opacity(todo.isDone ? 0.7 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .draggable(TodoDrag(id: todo.id)) { TodoDragChip(title: todo.title, tint: tint) }
        .contextMenu { TodoBlockMenu(todo: todo) }
        .help(todo.title)
    }

    private func detail(_ start: Date) -> String {
        let range = CalMath.range(start, todo.end ?? start)
        guard let area = todo.area else { return range }
        return "\(range) · \(area.name)"
    }
}

/// Length, unschedule and delete for a todo block.
struct TodoBlockMenu: View {
    @Bindable var todo: Todo
    @Environment(\.modelContext) private var context

    var body: some View {
        Button(todo.isDone ? "Mark as Not Done" : "Mark as Done") { todo.setDone(!todo.isDone) }
        Menu("Length") {
            ForEach([15, 30, 45, 60, 90, 120], id: \.self) { minutes in
                Button {
                    todo.durationMinutes = minutes
                    todo.updatedAt = Date()
                } label: {
                    if todo.plannedMinutes == minutes {
                        Label(CalMath.duration(minutes), systemImage: "checkmark")
                    } else {
                        Text(CalMath.duration(minutes))
                    }
                }
            }
        }
        Button("Remove Time") {
            if let day = todo.day { Planner.plan(todo, on: day) }
        }
        Button("Move to Inbox") {
            todo.day = nil
            todo.start = nil
            todo.updatedAt = Date()
        }
        Divider()
        Button("Delete", role: .destructive) { context.delete(todo) }
    }
}

/// What follows the pointer while a todo is dragged.
struct TodoDragChip: View {
    var title: String
    var tint: Color

    var body: some View {
        HStack(spacing: 8) {
            Circle().strokeBorder(tint, lineWidth: 1.5).frame(width: 13, height: 13)
            Text(title.isEmpty ? "To-do" : title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Dott.ink)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Dott.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(0.5), lineWidth: 1))
        .shadow(color: .black.opacity(0.15), radius: 10, y: 5)
        .rotationEffect(.degrees(-2))
    }
}

/// An all-day event: a tinted label held on by a strip of washi tape.
struct AllDayBanner: View {
    var event: DayEvent
    var height: CGFloat = 22
    @Environment(\.colorScheme) private var scheme

    private static let patterns: [WashiPattern] = [.stripes, .dots, .grid, .gingham, .zigzag]

    var body: some View {
        let color = event.color
        HStack(spacing: 5) {
            Text(event.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color.inked(scheme))
                .lineLimit(1)
            if let location = event.location, !location.isEmpty {
                Text(location)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Dott.inkSoft)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .frame(height: height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Dott.raised)
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color.opacity(scheme == .dark ? 0.22 : 0.12)))
        }
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(color.opacity(0.35), lineWidth: 0.75))
        .overlay(alignment: .leading) {
            WashiTape(color, pattern: pattern, width: 26, height: 11)
                .rotationEffect(.degrees(-24))
                .offset(x: -7)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(event.title), all day")
    }

    private var pattern: WashiPattern {
        let sum = event.id.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return Self.patterns[sum % Self.patterns.count]
    }
}

/// Details of an event, shown when it's clicked.
struct EventDetailCard: View {
    var event: DayEvent

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle().fill(event.color).frame(width: 8, height: 8)
                TagLabel(event.calendarTitle.isEmpty ? "Calendar" : event.calendarTitle)
            }
            Text(event.title)
                .font(DottFont.display(22))
                .foregroundStyle(Dott.ink)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text(timeText)
                } icon: {
                    Image(systemName: "clock")
                }
                if let location = event.location, !location.isEmpty {
                    Label(location, systemImage: "mappin.and.ellipse")
                }
                if let notes = event.notes, !notes.isEmpty {
                    Text(notes).foregroundStyle(Dott.inkSoft).lineLimit(4)
                }
            }
            .font(.system(size: 12.5))
            .foregroundStyle(Dott.inkSoft)
        }
        .padding(18)
        .frame(width: 270, alignment: .leading)
        .presentationCompactAdaptation(.popover)
    }

    private var timeText: String {
        let day = event.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        if event.isBanner { return "\(day) · all day" }
        return "\(day) · \(CalMath.range(event.start, event.end))"
    }
}

/// Shown instead of events until the calendar is connected.
struct CalendarAccessCard: View {
    var compact = false
    @Environment(CalendarService.self) private var calendar
    @Environment(\.openURL) private var openURL

    var body: some View {
        let unknown = calendar.access == .unknown
        let layout = compact
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        layout {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: unknown ? "calendar.badge.plus" : "calendar.badge.exclamationmark")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Dott.accent)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(unknown ? "Show your calendar here" : "Calendar access is off")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Dott.ink)
                    Text(unknown
                         ? "Dott can weave your events in between your to-dos, and add the events you plan."
                         : "Turn on Dott in System Settings › Privacy & Security › Calendars to see your events here.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Dott.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !compact { Spacer(minLength: 8) }
            Group {
                if unknown {
                    Button("Show Calendar") { Task { await calendar.requestAccess() } }
                        .buttonStyle(.glassProminent)
                } else {
                    Button("Open Settings") { openSettings() }
                        .buttonStyle(.glass)
                }
            }
            .controlSize(.regular)
            .frame(maxWidth: compact ? .infinity : nil, alignment: .trailing)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dottGlass(cornerRadius: 18)
    }

    private func openSettings() {
        #if os(macOS)
        let link = "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"
        #else
        let link = UIApplication.openSettingsURLString
        #endif
        if let url = URL(string: link) { openURL(url) }
    }
}

/// The glass prev / Today / next control.
struct CalendarStepper: View {
    var label: String = "Today"
    var isAtToday: Bool
    var onStep: (Bool) -> Void
    var onToday: () -> Void

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                Button { onStep(false) } label: {
                    Image(systemName: "chevron.left").frame(width: 14, height: 16)
                }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .help("Previous")
                Button(label, action: onToday)
                    .keyboardShortcut("t", modifiers: .command)
                    .tint(isAtToday ? nil : Dott.accent)
                    .help("Go to today")
                Button { onStep(true) } label: {
                    Image(systemName: "chevron.right").frame(width: 14, height: 16)
                }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .help("Next")
            }
            .buttonStyle(.glass)
            .font(.system(size: 13, weight: .semibold))
        }
    }
}
