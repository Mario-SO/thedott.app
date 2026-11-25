import CoreTransferable
import DottDesign
import DottModel
import SwiftData
import SwiftUI

// Shared by the Today and Calendar screens: date maths, the event cache, the
// todo drag payload, scheduling, and per-day timelines.

// MARK: Dates

/// Monday-first (ISO) weeks, as in Dott's design.
enum CalMath {
    static let calendar: Calendar = {
        var c = Calendar.current
        c.firstWeekday = 2
        c.minimumDaysInFirstWeek = 4
        return c
    }()

    static func day(_ date: Date) -> Date { Calendar.current.startOfDay(for: date) }

    static func adding(_ days: Int, to date: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: days, to: date) ?? date
    }

    static func isSameDay(_ a: Date, _ b: Date) -> Bool { Calendar.current.isDate(a, inSameDayAs: b) }
    static func isToday(_ date: Date) -> Bool { Calendar.current.isDateInToday(date) }

    /// The seven days (start of day) of the week containing `date`.
    static func week(containing date: Date) -> [Date] {
        let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? day(date)
        return (0..<7).map { adding($0, to: start) }
    }

    static func weekNumber(_ date: Date) -> Int { calendar.component(.weekOfYear, from: date) }

    /// Whole weeks covering the month of `date`, Monday first.
    static func monthGrid(for date: Date) -> [Date] {
        guard let month = calendar.dateInterval(of: .month, for: date) else { return week(containing: date) }
        var days: [Date] = []
        var cursor = week(containing: month.start)[0]
        while cursor < month.end || days.count % 7 != 0 {
            days.append(cursor)
            cursor = adding(1, to: cursor)
        }
        return days
    }

    static func isInMonth(_ date: Date, of reference: Date) -> Bool {
        calendar.isDate(date, equalTo: reference, toGranularity: .month)
    }

    /// Minutes since the start of `day` (can be negative or past 1440).
    static func minutes(_ date: Date, since day: Date) -> Double { date.timeIntervalSince(day) / 60 }

    static func time(_ date: Date) -> String { date.formatted(.dateTime.hour().minute()) }

    static func range(_ start: Date, _ end: Date) -> String { "\(time(start)) – \(time(end))" }

    /// "30m", "1h", "1h 30m".
    static func duration(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        switch (h, m) {
        case (0, _): return "\(m)m"
        case (_, 0): return "\(h)h"
        default: return "\(h)h \(m)m"
        }
    }

    /// "in 19 min", "in 2 h", or nil when it's far away or has started.
    static func countdown(to date: Date, from now: Date) -> String? {
        let minutes = Int(date.timeIntervalSince(now) / 60)
        guard minutes > 0, minutes <= 180 else { return nil }
        return minutes < 60 ? "in \(minutes) min" : "in \(minutes / 60) h"
    }
}

// MARK: Events

extension DayEvent {
    var color: Color { Color(hex: colorHex) }
    /// All-day, or long enough that it reads better as a banner than a block.
    var isBanner: Bool { isAllDay || durationMinutes >= 24 * 60 }

    func overlaps(day: Date) -> Bool {
        let start = CalMath.day(day)
        return end > start && self.start < CalMath.adding(1, to: start)
    }
}

extension Color {
    /// A darker (light mode) or lighter (dark mode) version that reads as text.
    func inked(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? mix(with: .white, by: 0.35) : mix(with: .black, by: 0.4)
    }
}

/// Reads events from `CalendarService` once per (range, revision, access) and
/// hands back the same array on every other body evaluation. Deliberately not
/// observable: views observe `CalendarService.revision` while asking for events.
@MainActor
final class EventWindow {
    private struct Key: Equatable {
        var start: Date
        var end: Date
        var revision: Int
        var access: CalendarService.Access
    }

    private var key: Key?
    private var cached: [DayEvent] = []

    func events(_ service: CalendarService, from start: Date, to end: Date) -> [DayEvent] {
        let key = Key(start: start, end: end, revision: service.revision, access: service.access)
        if key != self.key {
            cached = service.events(from: start, to: end)
            self.key = key
        }
        return cached
    }
}

// MARK: Todos

extension Todo {
    var tint: Color { area.map { Dott.color(named: $0.colorName) } ?? Dott.accent }
    var plannedMinutes: Int { max(15, durationMinutes ?? 30) }
    var end: Date? { start.map { $0.addingTimeInterval(Double(plannedMinutes) * 60) } }
}

/// A todo on the drag pasteboard: its UUID string.
struct TodoDrag: Transferable, Sendable {
    var id: UUID

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: { (drag: TodoDrag) in drag.id.uuidString }, importing: { (string: String) in
            guard let id = UUID(uuidString: string.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw CocoaError(.coderInvalidValue)
            }
            return TodoDrag(id: id)
        })
    }
}

/// Plans todos onto days and times.
@MainActor
enum Planner {
    static let step = 15
    static let defaultMinutes = 30

    /// Gives the todo a time block starting at `start` (keeps its duration, or 30 min).
    static func schedule(_ todo: Todo, at start: Date) {
        todo.day = CalMath.day(start)
        todo.start = start
        if todo.durationMinutes == nil { todo.durationMinutes = defaultMinutes }
        touched(todo)
    }

    /// Plans the todo for a day with no time ("Anytime").
    static func plan(_ todo: Todo, on day: Date) {
        todo.day = CalMath.day(day)
        todo.start = nil
        touched(todo)
    }

    static func schedule(id: UUID, at start: Date, in context: ModelContext) {
        guard let todo = try? DottStore.todo(id: id, in: context) else { return }
        withAnimation(.snappy(duration: 0.25)) { schedule(todo, at: start) }
    }

    static func plan(id: UUID, on day: Date, in context: ModelContext) {
        guard let todo = try? DottStore.todo(id: id, in: context) else { return }
        withAnimation(.snappy(duration: 0.25)) { plan(todo, on: day) }
    }

    @discardableResult
    static func add(_ title: String, day: Date?, start: Date? = nil, minutes: Int? = nil, in context: ModelContext) -> Todo {
        let todo = Todo(title: title, day: day, start: start, durationMinutes: start == nil ? nil : (minutes ?? defaultMinutes))
        let existing = (try? context.fetch(FetchDescriptor<Todo>())) ?? []
        todo.order = DottStore.nextOrder(existing)
        context.insert(todo)
        return todo
    }

    private static func touched(_ todo: Todo) {
        todo.updatedAt = Date()
        todo.lastAgent = nil
    }
}

/// Hands its content the todos planned on days in `from ..< to`.
struct CalTodoQuery<Content: View>: View {
    @Query private var todos: [Todo]
    private let content: ([Todo]) -> Content

    init(from: Date, to: Date, @ViewBuilder content: @escaping ([Todo]) -> Content) {
        _todos = Query(
            filter: #Predicate<Todo> { todo in
                todo.day != nil && todo.day! >= from && todo.day! < to
            },
            sort: [SortDescriptor(\Todo.order), SortDescriptor(\Todo.createdAt)]
        )
        self.content = content
    }

    var body: some View { content(todos) }
}

/// Hands its content the open todos planned before `day` (carried over).
struct CalOverdueQuery<Content: View>: View {
    @Query private var todos: [Todo]
    private let content: ([Todo]) -> Content

    init(before day: Date, @ViewBuilder content: @escaping ([Todo]) -> Content) {
        _todos = Query(
            filter: #Predicate<Todo> { todo in
                todo.isDone == false && todo.day != nil && todo.day! < day
            },
            sort: [SortDescriptor(\Todo.day), SortDescriptor(\Todo.order)]
        )
        self.content = content
    }

    var body: some View { content(todos) }
}

// MARK: A day's plan

/// One day's events and todos, sorted into banners, a timeline and "Anytime".
struct DayPlan {
    enum Entry: Identifiable {
        case event(DayEvent)
        case todo(Todo)

        var id: String {
            switch self {
            case .event(let e): "e-\(e.id)"
            case .todo(let t): "t-\(t.id.uuidString)"
            }
        }

        var start: Date {
            switch self {
            case .event(let e): e.start
            case .todo(let t): t.start ?? .distantPast
            }
        }
    }

    var banners: [DayEvent]
    var timed: [Entry]
    var anytimeOpen: [Todo]
    var anytimeDone: [Todo]
    var openCount: Int
    var todoCount: Int

    init(day: Date, events: [DayEvent], todos: [Todo]) {
        let dayEvents = events.filter { $0.overlaps(day: day) }
        let dayTodos = todos.filter { $0.day.map { CalMath.isSameDay($0, day) } ?? false }
        banners = dayEvents.filter(\.isBanner)
        let timedEvents = dayEvents.filter { !$0.isBanner }.map(Entry.event)
        let scheduled = dayTodos.filter { $0.start != nil }.map(Entry.todo)
        timed = (timedEvents + scheduled).sorted { a, b in
            if a.start != b.start { return a.start < b.start }
            if case .event = a { return true }
            return false
        }
        anytimeOpen = dayTodos.filter { $0.start == nil && !$0.isDone }
        anytimeDone = dayTodos.filter { $0.start == nil && $0.isDone }
        openCount = dayTodos.filter { !$0.isDone }.count
        todoCount = dayTodos.count
    }
}
