import DottDesign
import DottModel
import SwiftData
import SwiftUI

/// The month: a clean grid of days with coloured event dots (or, when there's
/// room, event titles); all-day events as a strip of washi tape.
struct MonthGrid: View {
    var month: Date
    var days: [Date]
    var events: [DayEvent]
    var todos: [Todo]
    var selected: Date
    /// Mac / iPad: tall cells with event titles. iPhone: dots.
    var detailed: Bool
    var onSelect: (Date) -> Void
    var onOpen: (Date) -> Void

    var body: some View {
        let byDay = Self.group(events, over: days)
        let openTodos = Dictionary(grouping: todos.filter { !$0.isDone && $0.day != nil }) { CalMath.day($0.day!) }
        let weeks = stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<min($0 + 7, days.count)]) }

        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(days.prefix(7), id: \.self) { day in
                    Text(day.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                        .font(DottFont.label(9))
                        .tracking(0.8)
                        .foregroundStyle(Dott.inkFaint)
                        .frame(maxWidth: .infinity, alignment: detailed ? .leading : .center)
                        .padding(.leading, detailed ? 10 : 0)
                }
            }
            .padding(.bottom, 8)

            ForEach(weeks, id: \.first) { week in
                Rectangle().fill(Dott.hairline).frame(height: 1)
                HStack(spacing: 0) {
                    ForEach(week, id: \.self) { day in
                        MonthCell(
                            day: day,
                            inMonth: CalMath.isInMonth(day, of: month),
                            isSelected: CalMath.isSameDay(day, selected),
                            events: byDay[day] ?? [],
                            openTodos: openTodos[day]?.count ?? 0,
                            detailed: detailed
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if CalMath.isSameDay(day, selected) { onOpen(day) } else { onSelect(day) }
                        }
                        .dropDestination(for: TodoDrag.self) { items, _ in
                            onDrop(items, day)
                        }
                        if detailed && day != week.last {
                            Rectangle().fill(Dott.hairline.opacity(0.6)).frame(width: 1)
                        }
                    }
                }
                .frame(maxHeight: detailed ? .infinity : nil)
            }
        }
    }

    @Environment(\.modelContext) private var context

    private func onDrop(_ items: [TodoDrag], _ day: Date) {
        for item in items { Planner.plan(id: item.id, on: day, in: context) }
    }

    /// Events by the days they touch (all-day and multi-day events on each day).
    static func group(_ events: [DayEvent], over days: [Date]) -> [Date: [DayEvent]] {
        var result: [Date: [DayEvent]] = [:]
        for day in days {
            let list = events.filter { $0.overlaps(day: day) && !($0.isBanner && $0.end <= day) }
            if !list.isEmpty {
                result[day] = list.sorted { a, b in
                    a.isBanner != b.isBanner ? a.isBanner : a.start < b.start
                }
            }
        }
        return result
    }
}

private struct MonthCell: View {
    var day: Date
    var inMonth: Bool
    var isSelected: Bool
    var events: [DayEvent]
    var openTodos: Int
    var detailed: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let today = CalMath.isToday(day)
        let banners = events.filter(\.isBanner)
        let timed = events.filter { !$0.isBanner }

        VStack(alignment: detailed ? .leading : .center, spacing: detailed ? 3 : 5) {
            number(today: today)
            if detailed {
                ForEach(banners.prefix(1), id: \.id) { banner in
                    AllDayBanner(event: banner, height: 18)
                        .padding(.leading, 4)
                }
                let room = banners.isEmpty ? 3 : 2
                ForEach(timed.prefix(room), id: \.id) { event in
                    HStack(spacing: 5) {
                        Circle().fill(event.color).frame(width: 6, height: 6)
                        Text(event.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Dott.ink)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text(CalMath.time(event.start))
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundStyle(Dott.inkFaint)
                            .lineLimit(1)
                    }
                }
                let more = timed.count - min(room, timed.count) + max(0, banners.count - 1)
                if more > 0 {
                    Text("+\(more) more").font(.system(size: 10, weight: .medium)).foregroundStyle(Dott.inkSoft)
                }
                Spacer(minLength: 0)
            } else {
                HStack(spacing: 3) {
                    ForEach(Array(timed.prefix(4).enumerated()), id: \.offset) { _, event in
                        Circle().fill(event.color).frame(width: 5, height: 5)
                    }
                    if openTodos > 0 {
                        Circle().strokeBorder(Dott.inkSoft, lineWidth: 1).frame(width: 5, height: 5)
                    }
                }
                .frame(height: 5)
                if let banner = banners.first {
                    WashiTape(banner.color, pattern: .stripes, width: 34, height: 6)
                        .rotationEffect(.degrees(-3))
                } else {
                    Color.clear.frame(height: 6)
                }
            }
        }
        .padding(detailed ? 6 : 4)
        .frame(maxWidth: .infinity, maxHeight: detailed ? .infinity : nil, alignment: detailed ? .topLeading : .top)
        .frame(height: detailed ? nil : 58)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Dott.accent.opacity(scheme == .dark ? 0.16 : 0.07))
                    .padding(2)
            }
        }
        .opacity(inMonth ? 1 : 0.4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityValue("\(events.count) events")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func number(today: Bool) -> some View {
        Text(day.formatted(.dateTime.day()))
            .font(DottFont.display(detailed ? 17 : 19))
            .foregroundStyle(today ? Dott.accent : (isSelected ? Dott.ink : Dott.ink.opacity(0.85)))
            .frame(minWidth: 24, minHeight: 24)
            .modifier(TodayInk(active: today, inset: -2))
            .padding(.leading, detailed ? 4 : 0)
            .padding(.top, 2)
    }
}

/// A day's agenda: banners, then events and timed to-dos in order, then the
/// rest of the day's to-dos. Used beside / below the month.
struct DayAgenda: View {
    var day: Date
    var events: [DayEvent]
    var todos: [Todo]
    @Environment(\.modelContext) private var context

    var body: some View {
        let plan = DayPlan(day: day, events: events, todos: todos)
        let eventCount = plan.banners.count + plan.timed.filter { if case .event = $0 { true } else { false } }.count

        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(Text(day.formatted(.dateTime.weekday(.wide)))) \(Text(day.formatted(.dateTime.day())).foregroundStyle(Dott.accent))")
                    .font(DottFont.display(26))
                    .foregroundStyle(Dott.ink)
                Text(summary(events: eventCount, open: plan.openCount))
                    .font(.system(size: 12))
                    .foregroundStyle(Dott.inkSoft)
            }

            VStack(alignment: .leading, spacing: 6) {
                ForEach(plan.banners, id: \.id) { AllDayBanner(event: $0).padding(.leading, 4) }
                ForEach(plan.timed) { entry in
                    switch entry {
                    case .event(let event):
                        AgendaEventRow(event: event)
                    case .todo(let todo):
                        HStack(spacing: 10) {
                            Text(CalMath.time(todo.start ?? day))
                                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(Dott.inkSoft)
                                .frame(width: 44, alignment: .trailing)
                            TodoRow(todo: todo, showsArea: false, showsTime: false)
                        }
                    }
                }
                if plan.timed.isEmpty && plan.banners.isEmpty {
                    Text("Nothing on the calendar")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Dott.inkFaint)
                        .padding(.vertical, 4)
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                TagLabel("Anytime")
                    .padding(.bottom, 4)
                ForEach(plan.anytimeOpen + plan.anytimeDone) { TodoRow(todo: $0) }
                QuickAddField(placeholder: "Add a to-do…") { title in
                    withAnimation(.snappy) { _ = Planner.add(title, day: day, in: context) }
                }
            }
        }
    }

    private func summary(events: Int, open: Int) -> String {
        let e = events == 1 ? "1 event" : "\(events) events"
        let t = open == 1 ? "1 to-do" : "\(open) to-dos"
        return "\(e) · \(t) open · Week \(CalMath.weekNumber(day))"
    }
}

/// "10:00 | Design review w/ Lena · 1h · Studio 2".
struct AgendaEventRow: View {
    var event: DayEvent
    @State private var showing = false

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(CalMath.time(event.start))
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(Dott.inkSoft)
                .frame(width: 44, alignment: .trailing)
            Capsule().fill(event.color).frame(width: 3, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Dott.ink)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Dott.inkSoft)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { showing = true }
        .popover(isPresented: $showing) { EventDetailCard(event: event) }
    }

    private var detail: String {
        var parts = [CalMath.duration(event.durationMinutes)]
        if let location = event.location, !location.isEmpty { parts.append(location) }
        return parts.joined(separator: " · ")
    }
}
