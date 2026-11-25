import DottDesign
import DottModel
import SwiftData
import SwiftUI

/// The day as one list: all-day banners, the "Anytime" to-dos, then events
/// and timed to-dos in order with a now-line between them.
struct TodayTimeline: View {
    var day: Date
    var plan: DayPlan
    static let gutter: CGFloat = 58

    @Environment(\.modelContext) private var context

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !plan.banners.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(plan.banners, id: \.id) { AllDayBanner(event: $0, height: 28) }
                }
                .padding(.leading, Self.gutter + 12)
            }

            anytime

            TimelineView(.everyMinute) { context in
                timeline(now: context.date)
            }
        }
    }

    // MARK: Anytime

    private var anytime: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                TagLabel("Anytime")
                Spacer()
                if !plan.anytimeOpen.isEmpty {
                    Text("\(plan.anytimeOpen.count) open")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(Dott.inkFaint)
                }
            }
            .padding(.bottom, 6)
            ForEach(plan.anytimeOpen) { TodoRow(todo: $0) }
            ForEach(plan.anytimeDone) { TodoRow(todo: $0) }
            QuickAddField(placeholder: placeholder) { title in
                withAnimation(.snappy) { _ = Planner.add(title, day: day, in: context) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .dottCard()
    }

    private var placeholder: String {
        CalMath.isToday(day) ? "Add a to-do for today…" : "Add a to-do for \(day.formatted(.dateTime.weekday(.wide)))…"
    }

    // MARK: Timeline

    @ViewBuilder
    private func timeline(now: Date) -> some View {
        let isToday = CalMath.isToday(day)
        let nowIndex: Int? = isToday ? (plan.timed.firstIndex { $0.start > now } ?? plan.timed.count) : nil
        let nextEventID: String? = plan.timed.first { entry in
            if case .event(let e) = entry { return e.start > now }
            return false
        }?.id

        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(plan.timed.enumerated()), id: \.element.id) { index, entry in
                if index == nowIndex {
                    NowMarker(now: now)
                }
                switch entry {
                case .event(let event):
                    TimelineEventRow(event: event, now: now, isNext: entry.id == nextEventID && isToday)
                case .todo(let todo):
                    TimelineTodoRow(todo: todo)
                }
            }
            if let nowIndex, nowIndex == plan.timed.count {
                NowMarker(now: now)
            }
            if plan.timed.isEmpty {
                Text("Nothing scheduled — a quiet day.")
                    .font(DottFont.display(17, italic: true))
                    .foregroundStyle(Dott.inkFaint)
                    .padding(.leading, Self.gutter + 12)
                    .padding(.vertical, 8)
            }
        }
    }
}

private struct TimelineEventRow: View {
    var event: DayEvent
    var now: Date
    var isNext: Bool
    @Environment(\.colorScheme) private var scheme
    @State private var showing = false

    var body: some View {
        let ongoing = event.start <= now && event.end > now
        let past = event.end <= now
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(CalMath.time(event.start))
                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(Dott.ink)
                Text(CalMath.duration(event.durationMinutes))
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(Dott.inkFaint)
            }
            .frame(width: TodayTimeline.gutter, alignment: .trailing)
            .padding(.top, 8)

            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(event.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Dott.ink)
                    HStack(spacing: 5) {
                        if let location = event.location, !location.isEmpty {
                            Image(systemName: "mappin.and.ellipse").imageScale(.small)
                            Text(location)
                            Text("·")
                        }
                        Text(CalMath.range(event.start, event.end))
                    }
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Dott.inkSoft)
                    .lineLimit(1)
                }
                Spacer(minLength: 4)
                if let badge = badge(ongoing: ongoing) {
                    Text(badge)
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(event.color.inked(scheme))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(event.color.opacity(0.14), in: Capsule())
                }
            }
            .frame(minHeight: minHeight, alignment: .topLeading)
            .eventCard(event.color)
            .fixedSize(horizontal: false, vertical: true)
            .opacity(past ? 0.55 : 1)
            .contentShape(Rectangle())
            .onTapGesture { showing = true }
            .popover(isPresented: $showing) { EventDetailCard(event: event) }
        }
    }

    /// Longer events get a little more room, without becoming a scale.
    private var minHeight: CGFloat {
        min(96, max(36, CGFloat(event.durationMinutes) * 0.55))
    }

    private func badge(ongoing: Bool) -> String? {
        if ongoing { return "now" }
        if isNext { return CalMath.countdown(to: event.start, from: now) }
        return nil
    }
}

private struct TimelineTodoRow: View {
    var todo: Todo

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(CalMath.time(todo.start ?? .now))
                .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                .foregroundStyle(Dott.inkSoft)
                .frame(width: TodayTimeline.gutter, alignment: .trailing)
            TodoRow(todo: todo, showsTime: false)
                .padding(.horizontal, 10)
        }
    }
}

private struct NowMarker: View {
    var now: Date

    var body: some View {
        HStack(spacing: 12) {
            Text(CalMath.time(now))
                .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Dott.accent, in: Capsule())
                .frame(width: TodayTimeline.gutter, alignment: .trailing)
            HStack(spacing: 0) {
                Circle().fill(Dott.accent).frame(width: 8, height: 8)
                Rectangle().fill(Dott.accent).frame(height: 1.5)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Now, \(CalMath.time(now))")
    }
}

/// Open to-dos from earlier days.
struct CarriedOverCard: View {
    var todos: [Todo]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                TagLabel("Carried over", color: Dott.red)
                Text("\(todos.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Dott.inkFaint)
                Spacer()
                Button("Move all to today") {
                    withAnimation(.snappy) {
                        for todo in todos { Planner.plan(todo, on: .now) }
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Dott.accent)
            }
            .padding(.bottom, 6)
            ForEach(todos) { todo in
                HStack(spacing: 8) {
                    TodoRow(todo: todo, showsTime: false)
                    if let day = todo.day {
                        Text(day.formatted(.dateTime.weekday(.abbreviated).day()))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Dott.red.opacity(0.8))
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .dottCard()
    }
}
