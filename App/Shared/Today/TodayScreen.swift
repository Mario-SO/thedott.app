import DottDesign
import DottModel
import SwiftData
import SwiftUI

/// Today: a big date, the week as pills, and one timeline for the selected
/// day with events and to-dos woven together.
struct TodayScreen: View {
    var body: some View {
        TodayContent()
            .calendarDebugOverrides()
    }
}

private struct TodayContent: View {
    @Environment(AppModel.self) private var model
    @Environment(CalendarService.self) private var calendar
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @State private var window = EventWindow()

    private var isCompact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    var body: some View {
        #if DEBUG
        if isCompact && CalendarDebug.screen == "calendar" {
            CalendarScreen()
        } else {
            page
        }
        #else
        page
        #endif
    }

    private var page: some View {
        let day = model.day
        let week = CalMath.week(containing: day)
        let events = window.events(calendar, from: week[0], to: CalMath.adding(7, to: week[0]))
        let today = CalMath.day(.now)

        return CalTodoQuery(from: day, to: CalMath.adding(1, to: day)) { todos in
            CalOverdueQuery(before: today) { overdue in
                let plan = DayPlan(day: day, events: events, todos: todos)
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        TodayHeader(day: day, plan: plan, isCompact: isCompact) { forward in
                            withAnimation(.snappy) { model.shiftDay(by: forward ? 1 : -1) }
                        } onToday: {
                            withAnimation(.snappy) { model.go(toDay: .now) }
                        }

                        CalendarWeekStrip(
                            days: week,
                            selected: day,
                            events: events,
                            onSelect: { day in withAnimation(.snappy) { model.go(toDay: day) } },
                            onShiftWeek: { forward in withAnimation(.snappy) { model.shift(by: .week, forward: forward) } }
                        )

                        if calendar.access != .granted {
                            CalendarAccessCard(compact: isCompact)
                        }

                        if CalMath.isToday(day) && !overdue.isEmpty {
                            CarriedOverCard(todos: overdue)
                        }

                        TodayTimeline(day: day, plan: plan)
                    }
                    .padding(.horizontal, isCompact ? 16 : 32)
                    .padding(.top, isCompact ? 8 : 24)
                    .padding(.bottom, 32)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.never)
            }
        }
        .background(Dott.canvas)
        #if os(iOS)
        .toolbar(isCompact ? .hidden : .automatic, for: .navigationBar)
        #endif
    }
}

/// "NOVEMBER 2026 · WEEK 48", a serif "Wed 25" with the number in accent
/// (circled in ink when it's today), and the day in one line.
private struct TodayHeader: View {
    var day: Date
    var plan: DayPlan
    var isCompact: Bool
    var onStep: (Bool) -> Void
    var onToday: () -> Void

    var body: some View {
        let isToday = CalMath.isToday(day)
        let size: CGFloat = isCompact ? 46 : 56
        let allDone = plan.todoCount > 0 && plan.openCount == 0

        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center) {
                TagLabel("\(day.formatted(.dateTime.month(.wide).year())) · Week \(CalMath.weekNumber(day))")
                Spacer()
                CalendarStepper(isAtToday: isToday, onStep: onStep, onToday: onToday)
                    .controlSize(isCompact ? .small : .regular)
            }

            HStack(alignment: .center, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: size * 0.2) {
                    Text(day.formatted(.dateTime.weekday(.abbreviated)))
                        .font(DottFont.display(size))
                        .foregroundStyle(Dott.ink)
                    Text(day.formatted(.dateTime.day()))
                        .font(DottFont.display(size, italic: true))
                        .foregroundStyle(Dott.accent)
                        .padding(.horizontal, 4)
                        .modifier(TodayInk(active: isToday, inset: -2))
                }
                if plan.openCount > 0 {
                    Scribble("you got this ♡", color: Dott.accent, size: isCompact ? 20 : 24, angle: -5)
                        .offset(y: 6)
                        .transition(.opacity)
                } else if allDone {
                    Sticker(.text("done!", Dott.green), size: isCompact ? 38 : 44, angle: -9)
                        .offset(y: 4)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
                Spacer(minLength: 0)
            }
            .animation(.spring(duration: 0.35, bounce: 0.3), value: allDone)

            Text(summary)
                .font(.system(size: 13))
                .foregroundStyle(Dott.inkSoft)
        }
    }

    private var summary: String {
        let events = plan.banners.count + plan.timed.filter { if case .event = $0 { true } else { false } }.count
        let eventText = events == 1 ? "1 event" : "\(events) events"
        if plan.todoCount > 0 && plan.openCount == 0 {
            return "\(eventText) · every to-do done"
        }
        let todoText = plan.openCount == 1 ? "1 to-do open" : "\(plan.openCount) to-dos open"
        return "\(eventText) · \(todoText)"
    }
}

#if DEBUG
#Preview("Today · light") {
    CalendarPreviewHost { NavigationStack { TodayScreen() } }
        .frame(width: 760, height: 900)
}

#Preview("Today · dark") {
    CalendarPreviewHost { NavigationStack { TodayScreen() } }
        .frame(width: 760, height: 900)
        .preferredColorScheme(.dark)
}
#endif
