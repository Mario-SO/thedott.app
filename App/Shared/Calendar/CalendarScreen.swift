import DottDesign
import DottModel
import SwiftData
import SwiftUI

/// Day / week / month. Mac and iPad: the week grid with a planning rail to
/// drag to-dos from. iPhone: month with the day's agenda, or a single day.
struct CalendarScreen: View {
    var body: some View {
        CalendarContent()
            .calendarDebugOverrides()
    }
}

private struct CalendarContent: View {
    @Environment(AppModel.self) private var model
    @Environment(CalendarService.self) private var calendar
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @State private var window = EventWindow()
    @State private var width: CGFloat = 1200

    private var isCompact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    /// The week is too narrow for a phone: there it shows the month.
    private var mode: AppModel.CalendarMode {
        isCompact && model.calendarMode == .week ? .month : model.calendarMode
    }

    private var days: [Date] {
        switch mode {
        case .day: isCompact ? CalMath.week(containing: model.day) : [model.day]
        case .week: CalMath.week(containing: model.day)
        case .month: CalMath.monthGrid(for: model.day)
        }
    }

    var body: some View {
        let days = days
        let start = days[0]
        let end = CalMath.adding(1, to: days[days.count - 1])
        let events = window.events(calendar, from: start, to: end)

        CalTodoQuery(from: start, to: end) { todos in
            if isCompact {
                compactBody(days: days, events: events, todos: todos)
            } else {
                regularBody(days: days, events: events, todos: todos)
            }
        }
        .background(Dott.canvas)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        #if os(iOS)
        .toolbar(isCompact ? .hidden : .automatic, for: .navigationBar)
        #endif
        .toolbar {
            if !isCompact {
                ToolbarItem(placement: .principal) {
                    modePicker(AppModel.CalendarMode.allCases)
                        .frame(width: 230)
                }
            }
        }
    }

    // MARK: Mac & iPad

    private func regularBody(days: [Date], events: [DayEvent], todos: [Todo]) -> some View {
        let dayTodos = todos.filter { $0.day.map { CalMath.isSameDay($0, model.day) } ?? false }
        let showsSide = width > 820
        return HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                header
                if calendar.access != .granted {
                    CalendarAccessCard()
                        .padding(.horizontal, 18)
                        .padding(.bottom, 10)
                }
                switch mode {
                case .week, .day:
                    TimeGrid(
                        days: days,
                        events: events,
                        todos: todos,
                        selectedDay: model.day,
                        showsDayHeader: mode == .week,
                        onSelectDay: { day in withAnimation(.snappy) { model.go(toDay: day) } },
                        onOpenDay: { day in
                            model.go(toDay: day)
                            model.calendarMode = .day
                        }
                    )
                    .id(mode)
                case .month:
                    MonthGrid(
                        month: model.day,
                        days: days,
                        events: events,
                        todos: todos,
                        selected: model.day,
                        detailed: true,
                        onSelect: { day in withAnimation(.snappy) { model.go(toDay: day) } },
                        onOpen: { day in
                            model.go(toDay: day)
                            model.calendarMode = .day
                        }
                    )
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .dottCard(cornerRadius: 18)

            if showsSide {
                if mode == .month {
                    ScrollView {
                        DayAgenda(day: model.day, events: events, todos: todos)
                            .padding(18)
                    }
                    .scrollIndicators(.never)
                    .frame(width: 300)
                    .frame(maxHeight: .infinity)
                    .dottCard(cornerRadius: 18)
                } else {
                    PlanningRail(day: model.day, todos: dayTodos)
                        .frame(width: 290)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .padding(.top, 6)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            title(size: 34)
            if mode == .week {
                Text(weekRange)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Dott.inkSoft)
            }
            if mode != .month {
                RubberStamp("Week \(CalMath.weekNumber(model.day))", color: Dott.accent, angle: -5)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }
            Spacer(minLength: 12)
            stepper
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 6 }
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private func title(size: CGFloat) -> some View {
        let day = model.day
        switch mode {
        case .day:
            Text("\(Text(day.formatted(.dateTime.weekday(.wide)))) \(Text(day.formatted(.dateTime.day())).foregroundStyle(Dott.accent)) \(Text(day.formatted(.dateTime.month(.wide))).italic().foregroundStyle(Dott.inkSoft))")
                .font(DottFont.display(size))
                .foregroundStyle(Dott.ink)
                .lineLimit(1)
        case .week, .month:
            let reference = mode == .week ? (days.first ?? day) : day
            Text("\(Text(monthTitle(for: reference))) \(Text(day.formatted(.dateTime.year())).italic().foregroundStyle(Dott.inkSoft))")
                .font(DottFont.display(size))
                .foregroundStyle(Dott.ink)
                .lineLimit(1)
        }
    }

    /// "November", or "Nov – Dec" for a week spanning two months.
    private func monthTitle(for reference: Date) -> String {
        if mode == .week, let first = days.first, let last = days.last, !CalMath.isInMonth(first, of: last) {
            return "\(first.formatted(.dateTime.month(.abbreviated))) – \(last.formatted(.dateTime.month(.abbreviated)))"
        }
        return (mode == .month ? model.day : reference).formatted(.dateTime.month(.wide))
    }

    private var weekRange: String {
        guard let first = days.first, let last = days.last else { return "" }
        return (first..<last).formatted(.interval.day().month(.abbreviated))
    }

    private var stepper: some View {
        CalendarStepper(isAtToday: isShowingToday) { forward in
            withAnimation(.snappy) { model.shift(by: mode, forward: forward) }
        } onToday: {
            withAnimation(.snappy) { model.go(toDay: .now) }
        }
    }

    private var isShowingToday: Bool {
        switch mode {
        case .day: CalMath.isToday(model.day)
        case .week: CalMath.week(containing: model.day).contains(where: CalMath.isToday)
        case .month: CalMath.isInMonth(.now, of: model.day)
        }
    }

    private func modePicker(_ modes: [AppModel.CalendarMode]) -> some View {
        Picker("View", selection: Binding(
            get: { mode },
            set: { new in withAnimation(.snappy) { model.calendarMode = new } }
        )) {
            ForEach(modes) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    // MARK: iPhone

    private func compactBody(days: [Date], events: [DayEvent], todos: [Todo]) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    title(size: mode == .day ? 26 : 32)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 8)
                    stepper
                }
                modePicker([.day, .month])
                if calendar.access != .granted {
                    CalendarAccessCard(compact: true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 10)

            switch mode {
            case .day:
                CalendarWeekStrip(
                    days: CalMath.week(containing: model.day),
                    selected: model.day,
                    events: events,
                    onSelect: { day in withAnimation(.snappy) { model.go(toDay: day) } },
                    onShiftWeek: { forward in withAnimation(.snappy) { model.shift(by: .week, forward: forward) } }
                )
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                TimeGrid(
                    days: [model.day],
                    events: events,
                    todos: todos,
                    selectedDay: model.day,
                    showsDayHeader: false
                )
                .background(Dott.surface)
            case .week, .month:
                ScrollView {
                    VStack(spacing: 16) {
                        MonthGrid(
                            month: model.day,
                            days: days,
                            events: events,
                            todos: todos,
                            selected: model.day,
                            detailed: false,
                            onSelect: { day in withAnimation(.snappy) { model.go(toDay: day) } },
                            onOpen: { day in
                                model.go(toDay: day)
                                model.calendarMode = .day
                            }
                        )
                        .padding(.horizontal, 10)

                        DayAgenda(day: model.day, events: events, todos: todos)
                            .padding(18)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .dottCard(cornerRadius: 26)
                            .overlay(alignment: .top) {
                                Capsule().fill(Dott.hairline).frame(width: 36, height: 5).padding(.top, 7)
                            }
                            .padding(.horizontal, 10)
                    }
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.never)
            }
        }
    }
}

#if DEBUG
#Preview("Week · light") {
    CalendarPreviewHost(mode: .week) { CalendarScreen() }
        .frame(width: 1280, height: 820)
}

#Preview("Week · dark") {
    CalendarPreviewHost(mode: .week) { CalendarScreen() }
        .frame(width: 1280, height: 820)
        .preferredColorScheme(.dark)
}

#Preview("Day · light") {
    CalendarPreviewHost(mode: .day) { CalendarScreen() }
        .frame(width: 1100, height: 820)
}

#Preview("Month · light") {
    CalendarPreviewHost(mode: .month) { CalendarScreen() }
        .frame(width: 1280, height: 820)
}

#Preview("Month · dark") {
    CalendarPreviewHost(mode: .month) { CalendarScreen() }
        .frame(width: 1280, height: 820)
        .preferredColorScheme(.dark)
}
#endif
