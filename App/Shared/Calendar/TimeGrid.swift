import DottDesign
import DottModel
import SwiftData
import SwiftUI

/// Day columns over an hour grid: all-day banners on top, timed events and
/// scheduled todos placed by time, a now-line, click-to-create, and todo drops.
/// The week shows seven columns; the day view reuses it with one.
struct TimeGrid: View {
    var days: [Date]
    /// Events overlapping `days` (timed and all-day).
    var events: [DayEvent]
    /// Todos planned on `days`.
    var todos: [Todo]
    var selectedDay: Date
    var showsDayHeader = true
    var onSelectDay: (Date) -> Void = { _ in }
    var onOpenDay: (Date) -> Void = { _ in }

    @Environment(\.modelContext) private var context
    @Environment(CalendarService.self) private var calendar
    @State private var scroll = ScrollPosition(y: 7.75 * Dott.hourHeight)
    @State private var draft: SlotDraft?
    @State private var shownEvent: PlacedEventID?
    @State private var shownBanner: PlacedEventID?
    @State private var dropSlot: Slot?

    static let gutter: CGFloat = 56
    private let hour = Dott.hourHeight
    /// Room above midnight so the first label isn't clipped.
    private let inset: CGFloat = 10

    struct Slot: Equatable {
        var dayIndex: Int
        var minutes: Int
    }

    struct SlotDraft: Identifiable {
        let id = UUID()
        var slot: Slot
        var start: Date
        var rect: CGRect
    }

    struct PlacedEventID: Identifiable {
        var event: DayEvent
        var id: String { event.id }
    }

    var body: some View {
        let layout = columnLayout()
        VStack(spacing: 0) {
            if showsDayHeader {
                dayHeader
            }
            if days.count > 1 || events.contains(where: { $0.isBanner && $0.overlaps(day: days[0]) }) {
                allDayRow
                Rectangle().fill(Dott.hairline).frame(height: 1)
            }
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    hourGutter
                    GeometryReader { geo in
                        grid(layout, size: geo.size)
                    }
                }
                .frame(height: hour * 24 + inset * 2)
                .overlay(alignment: .topLeading) { nowLine }
            }
            .scrollPosition($scroll)
            .scrollIndicators(.never)
        }
    }

    // MARK: Layout

    private var todayIndex: Int? { days.firstIndex(where: CalMath.isToday) }

    private func columnLayout() -> [[PlacedItem]] {
        let timed = events.filter { !$0.isBanner }
        let scheduled = todos.filter { $0.start != nil }
        return days.map { day in
            var items = timed.filter { $0.overlaps(day: day) }.map(TimedItem.init)
            items += scheduled
                .filter { $0.start.map { CalMath.isSameDay($0, day) } ?? false }
                .compactMap(TimedItem.init)
            return TimeLayout.place(items, on: day)
        }
    }

    private func y(_ minutes: Double) -> CGFloat { inset + CGFloat(minutes / 60) * hour }

    private func slot(at point: CGPoint, width: CGFloat) -> Slot {
        let columnWidth = width / CGFloat(max(1, days.count))
        let index = min(max(Int(point.x / columnWidth), 0), days.count - 1)
        let raw = Double((point.y - inset) / hour * 60)
        let minutes = min(max(Int((raw / Double(Planner.step)).rounded(.down)) * Planner.step, 0), 24 * 60 - Planner.step)
        return Slot(dayIndex: index, minutes: minutes)
    }

    private func date(for slot: Slot) -> Date {
        days[slot.dayIndex].addingTimeInterval(Double(slot.minutes) * 60)
    }

    private func rect(for slot: Slot, minutes: Int, width: CGFloat) -> CGRect {
        let columnWidth = width / CGFloat(max(1, days.count))
        return CGRect(
            x: CGFloat(slot.dayIndex) * columnWidth + 3,
            y: y(Double(slot.minutes)),
            width: columnWidth - 6,
            height: CGFloat(minutes) / 60 * hour - 2
        )
    }

    // MARK: Header

    private var dayHeader: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: Self.gutter, height: 1)
            ForEach(days, id: \.self) { day in
                WeekDayHeader(day: day, isSelected: CalMath.isSameDay(day, selectedDay))
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { onSelectDay(day) }
                    .simultaneousGesture(TapGesture(count: 2).onEnded { onOpenDay(day) })
                    .dropDestination(for: TodoDrag.self) { items, _ in
                        for item in items { Planner.plan(id: item.id, on: day, in: context) }
                    }
            }
        }
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    // MARK: All-day

    private var allDayRow: some View {
        let lanes = TimeLayout.lanes(events.filter(\.isBanner), across: days)
        let laneCount = (lanes.map(\.lane).max() ?? -1) + 1
        let rowHeight: CGFloat = 26
        return HStack(alignment: .top, spacing: 0) {
            Text("all-day")
                .font(DottFont.display(11.5, italic: true))
                .foregroundStyle(Dott.inkFaint)
                .frame(width: Self.gutter - 10, alignment: .trailing)
                .padding(.trailing, 10)
                .padding(.top, 9)
            GeometryReader { geo in
                let columnWidth = geo.size.width / CGFloat(max(1, days.count))
                ZStack(alignment: .topLeading) {
                    HStack(spacing: 0) {
                        ForEach(days, id: \.self) { day in
                            Color.clear
                                .contentShape(Rectangle())
                                .dropDestination(for: TodoDrag.self) { items, _ in
                                    for item in items { Planner.plan(id: item.id, on: day, in: context) }
                                }
                        }
                    }
                    ForEach(lanes, id: \.event.id) { lane in
                        AllDayBanner(event: lane.event)
                            .frame(width: CGFloat(lane.last - lane.first + 1) * columnWidth - 8)
                            .offset(x: CGFloat(lane.first) * columnWidth + 4, y: 5 + CGFloat(lane.lane) * rowHeight)
                            .onTapGesture { shownBanner = PlacedEventID(event: lane.event) }
                    }
                }
            }
        }
        .frame(height: max(1, CGFloat(laneCount)) * rowHeight + 8)
        .popover(item: $shownBanner) { EventDetailCard(event: $0.event) }
    }

    // MARK: Gutter

    private var hourGutter: some View {
        ZStack(alignment: .topTrailing) {
            ForEach(1..<24, id: \.self) { h in
                Text(hourLabel(h))
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(Dott.inkFaint)
                    .frame(width: Self.gutter - 12, alignment: .trailing)
                    .offset(y: y(Double(h * 60)) - 7)
            }
        }
        .frame(width: Self.gutter, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func hourLabel(_ h: Int) -> String {
        let date = Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: SampleData.referenceDay) ?? .now
        return date.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)))
    }

    // MARK: Grid

    @ViewBuilder
    private func grid(_ layout: [[PlacedItem]], size: CGSize) -> some View {
        let columnWidth = size.width / CGFloat(max(1, days.count))
        ZStack(alignment: .topLeading) {
            GridBackdrop(columns: days.count, todayIndex: days.count > 1 ? todayIndex : nil, hour: hour, inset: inset)
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { point in
                    let slot = slot(at: point, width: size.width)
                    draft = SlotDraft(slot: slot, start: date(for: slot), rect: rect(for: slot, minutes: 30, width: size.width))
                }

            ForEach(Array(layout.enumerated()), id: \.offset) { index, column in
                ForEach(column) { placed in
                    let width = columnWidth / CGFloat(placed.columns)
                    let height = max(18, CGFloat(placed.lengthMinutes) / 60 * hour - 2)
                    itemView(placed, height: height, width: width - 4)
                        .frame(width: max(10, width - 4), height: height)
                        .offset(x: CGFloat(index) * columnWidth + CGFloat(placed.column) * width + 2, y: y(placed.topMinutes) + 1)
                }
            }

            if let draft {
                SlotGhost(label: CalMath.time(draft.start), solid: true)
                    .frame(width: draft.rect.width, height: draft.rect.height)
                    .offset(x: draft.rect.minX, y: draft.rect.minY)
                    .allowsHitTesting(false)
            }
            if let dropSlot {
                let r = rect(for: dropSlot, minutes: Planner.defaultMinutes, width: size.width)
                SlotGhost(label: CalMath.time(date(for: dropSlot)), solid: false)
                    .frame(width: r.width, height: r.height)
                    .offset(x: r.minX, y: r.minY)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .dropDestination(for: TodoDrag.self) { items, session in
            let slot = slot(at: session.location, width: size.width)
            for item in items { Planner.schedule(id: item.id, at: date(for: slot), in: context) }
            dropSlot = nil
        }
        .onDropHover { point in
            let next = point.map { slot(at: $0, width: size.width) }
            if next != dropSlot { dropSlot = next }
        }
        .popover(item: $draft, attachmentAnchor: .rect(.rect(draft?.rect ?? .zero)), arrowEdge: .trailing) { draft in
            NewItemPopover(start: draft.start, canCreateEvent: calendar.access == .granted) { title, kind in
                create(title, kind: kind, at: draft.start)
                self.draft = nil
            } onCancel: {
                self.draft = nil
            }
        }
    }

    @ViewBuilder
    private func itemView(_ placed: PlacedItem, height: CGFloat, width: CGFloat) -> some View {
        switch placed.item.kind {
        case .event(let event):
            GridEventBlock(event: event, height: height, width: width)
                .onTapGesture { shownEvent = PlacedEventID(event: event) }
                .popover(item: Binding(
                    get: { shownEvent?.id == event.id ? shownEvent : nil },
                    set: { shownEvent = $0 }
                )) { EventDetailCard(event: $0.event) }
        case .todo(let todo):
            GridTodoBlock(todo: todo, height: height)
        }
    }

    private func create(_ title: String, kind: NewItemPopover.Kind, at start: Date) {
        switch kind {
        case .todo:
            withAnimation(.snappy(duration: 0.25)) {
                _ = Planner.add(title, day: start, start: start, in: context)
            }
        case .event:
            _ = try? calendar.createEvent(.init(title: title, start: start, end: start.addingTimeInterval(3600)))
        }
    }

    // MARK: Now

    @ViewBuilder
    private var nowLine: some View {
        if let todayIndex {
            TimelineView(.everyMinute) { context in
                let now = context.date
                let minutes = CalMath.minutes(now, since: days[todayIndex])
                GeometryReader { geo in
                    let gridWidth = geo.size.width - Self.gutter
                    let columnWidth = gridWidth / CGFloat(days.count)
                    let lineY = y(minutes)
                    ZStack(alignment: .topLeading) {
                        // Faint across the week, solid across today.
                        Rectangle()
                            .fill(Dott.accent.opacity(0.28))
                            .frame(width: gridWidth, height: 1)
                            .offset(x: Self.gutter, y: lineY)
                        Rectangle()
                            .fill(Dott.accent)
                            .frame(width: columnWidth, height: 2)
                            .offset(x: Self.gutter + CGFloat(todayIndex) * columnWidth, y: lineY - 0.5)
                        Circle()
                            .fill(Dott.accent)
                            .frame(width: 8, height: 8)
                            .offset(x: Self.gutter + CGFloat(todayIndex) * columnWidth - 4, y: lineY - 3.5)
                        Text(CalMath.time(now))
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Dott.accent, in: Capsule())
                            .frame(width: Self.gutter - 4, alignment: .trailing)
                            .offset(y: lineY - 8)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }
}

/// Hour hairlines, column separators and today's tint, drawn in one pass.
private struct GridBackdrop: View {
    var columns: Int
    var todayIndex: Int?
    var hour: CGFloat
    var inset: CGFloat

    var body: some View {
        Canvas { context, size in
            let columnWidth = size.width / CGFloat(max(1, columns))
            if let todayIndex {
                let rect = CGRect(x: CGFloat(todayIndex) * columnWidth, y: 0, width: columnWidth, height: size.height)
                context.fill(Path(rect), with: .color(Dott.accent.opacity(0.04)))
            }
            var lines = Path()
            for h in 0...24 {
                let y = inset + CGFloat(h) * hour
                lines.move(to: CGPoint(x: 0, y: y))
                lines.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(lines, with: .color(Dott.hairline), lineWidth: 1)
            var halves = Path()
            for h in 0..<24 {
                let y = inset + (CGFloat(h) + 0.5) * hour
                halves.move(to: CGPoint(x: 0, y: y))
                halves.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(halves, with: .color(Dott.hairline.opacity(0.45)), style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
            if columns > 1 {
                var separators = Path()
                for c in 0...columns {
                    let x = CGFloat(c) * columnWidth
                    separators.move(to: CGPoint(x: x, y: 0))
                    separators.addLine(to: CGPoint(x: x, y: size.height))
                }
                context.stroke(separators, with: .color(Dott.hairline), lineWidth: 1)
            }
        }
    }
}

/// Where a new or dropped todo will land.
private struct SlotGhost: View {
    var label: String
    var solid: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Dott.accent.opacity(solid ? 0.14 : 0.08))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Dott.accent.opacity(0.7), style: StrokeStyle(lineWidth: 1.2, dash: solid ? [] : [4, 3]))
            )
            .overlay(alignment: .topLeading) {
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Dott.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
            }
    }
}

/// "WED" over a serif "25"; today's number in accent, circled in ink.
struct WeekDayHeader: View {
    var day: Date
    var isSelected: Bool

    var body: some View {
        let today = CalMath.isToday(day)
        VStack(spacing: 3) {
            Text(day.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                .font(DottFont.label(9.5))
                .tracking(0.8)
                .foregroundStyle(today ? Dott.accent : Dott.inkSoft)
            Text(day.formatted(.dateTime.day()))
                .font(DottFont.display(24))
                .foregroundStyle(today ? Dott.accent : Dott.ink)
                .frame(minWidth: 30)
                .modifier(TodayInk(active: today, inset: -3))
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 10)
        .background {
            if isSelected && !today {
                Capsule().fill(Dott.shade)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The ink circle around today's date.
struct TodayInk: ViewModifier {
    var active: Bool
    var inset: CGFloat = -5

    func body(content: Content) -> some View {
        if active {
            content.inkCircled(Dott.accent, lineWidth: 1.6, inset: inset, seed: 2)
        } else {
            content
        }
    }
}

extension View {
    /// Live drop location while a drag hovers (needs iOS 27; macOS 26), nil when it leaves.
    @ViewBuilder
    func onDropHover(_ update: @escaping (CGPoint?) -> Void) -> some View {
        if #available(iOS 27.0, macOS 26.0, *) {
            onDropSessionUpdated { session in
                switch session.phase {
                case .entering, .active: update(session.location)
                default: update(nil)
                }
            }
        } else {
            self
        }
    }
}
