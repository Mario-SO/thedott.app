import DottModel
import Foundation
import SwiftData

/// get_agenda and the todo tools. Every todo an agent creates or changes
/// records it in `lastAgent`, which the todo's row shows.
extension AgentTools {
    // MARK: - Formatting

    static func priorityName(_ p: Int) -> String? {
        switch p {
        case 1: "low priority"
        case 2: "medium priority"
        case 3: "high priority"
        default: nil
        }
    }

    /// “11:00–11:30”, “11:00”, or nil without a time block.
    static func timeBlock(_ t: Todo, _ d: AgentDates) -> String? {
        guard let start = t.start else { return nil }
        guard let minutes = t.durationMinutes, minutes > 0 else { return d.clock(start) }
        return "\(d.clock(start))–\(d.clock(start.addingTimeInterval(TimeInterval(minutes * 60))))"
    }

    /// “- [ ] 11:00–11:30 Title · Work · high priority · changed by Codex [id: …]”.
    static func todoLine(_ t: Todo, _ d: AgentDates, showDay: Bool) -> String {
        var head = "- [\(t.isDone ? "x" : " ")] "
        var parts: [String] = []
        if showDay {
            var when = t.day.map { d.dayLabel($0) } ?? "inbox (no day)"
            if let time = timeBlock(t, d) { when += " \(time)" }
            parts.append(when)
            head += t.title
        } else {
            head += (timeBlock(t, d).map { "\($0) " } ?? "") + t.title
        }
        if let area = t.area { parts.append(area.name) }
        if let p = priorityName(t.priority) { parts.append(p) }
        if let agent = t.lastAgent { parts.append("changed by \(agent)") }
        if !t.details.isEmpty { parts.append("has details") }
        return ([head] + parts).joined(separator: " · ") + " [id: \(t.id.uuidString)]"
    }

    /// A todo in full, for create_todo and update_todo.
    static func describe(_ t: Todo, _ d: AgentDates) -> String {
        var lines = ["- title: \(t.title)", "- status: \(t.isDone ? "done" : "open")"]
        lines.append("- list: \(t.area?.name ?? "none")")
        lines.append("- day: \(t.day.map { d.dayLabel($0) } ?? "none (inbox)")")
        if let start = t.start {
            lines.append("- time: \(d.moment(start))" + (t.durationMinutes.map { ", \($0) min" } ?? ""))
        }
        if let p = priorityName(t.priority) { lines.append("- priority: \(p.replacingOccurrences(of: " priority", with: ""))") }
        if !t.details.isEmpty { lines.append("- details: \(t.details)") }
        return lines.joined(separator: "\n")
    }

    /// Timed todos first, by time; then the rest in the user's order.
    static func dayOrder(_ a: Todo, _ b: Todo) -> Bool {
        switch (a.start, b.start) {
        case let (x?, y?) where x != y: return x < y
        case (.some, nil): return true
        case (nil, .some): return false
        default: return a.order != b.order ? a.order < b.order : a.createdAt < b.createdAt
        }
    }

    static func allTodos(_ ctx: AgentToolContext) throws -> [Todo] {
        try ctx.context.fetch(FetchDescriptor<Todo>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.createdAt)]))
    }

    static func findTodo(_ ctx: AgentToolContext) throws -> Todo {
        let id = try uuid(ctx, kind: "todo", hint: "list_todos or get_agenda")
        guard let todo = try DottStore.todo(id: id, in: ctx.context) else {
            throw AgentToolError("No todo with id \(id.uuidString). It may have been deleted; call list_todos for current ids.", log: "no such todo")
        }
        return todo
    }

    // MARK: - get_agenda

    static func getAgenda(_ ctx: AgentToolContext) throws -> AgentToolResult {
        let d = ctx.dates
        let first = try ctx.string("date").map { try d.day($0, argument: "date") } ?? d.today
        let count = try ctx.int("days") ?? 1
        let end = d.addingDays(count, to: first)
        let includesToday = first <= d.today && d.today < end
        let calendar = ctx.world.calendar
        let calendarOK = calendar.access == .granted
        let todos = try allTodos(ctx)

        var lines: [String] = []
        if count == 1 {
            lines.append("Agenda for \(d.heading(first)).")
        } else {
            lines.append("Agenda for \(d.dayLabel(first)) – \(d.dayLabel(d.addingDays(count - 1, to: first))).")
        }
        lines.append(d.zoneLine(first))
        if !calendarOK {
            lines.append("Calendar events aren't included: Dott isn't allowed to read the calendar. Ask the user to open Dott and allow Calendar access.")
        }

        if includesToday {
            let overdue = todos.filter { !$0.isDone && ($0.day.map { $0 < d.today } ?? false) }
                .sorted { ($0.day ?? .distantPast) < ($1.day ?? .distantPast) }
            if !overdue.isEmpty {
                lines.append("")
                lines.append("Overdue, open from earlier days (\(overdue.count)):")
                lines += overdue.map { todoLine($0, d, showDay: true) }
            }
        }

        var eventCount = 0, todoCount = 0
        for i in 0..<count {
            let day = d.addingDays(i, to: first)
            let next = d.addingDays(1, to: day)
            lines.append("")
            lines.append("## \(d.heading(day))")
            if calendarOK {
                let events = calendar.events(from: day, to: next)
                    .sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
                eventCount += events.count
                if events.isEmpty {
                    lines.append("Events: none")
                } else {
                    lines.append("Events (\(events.count)):")
                    lines += events.map { eventLine($0, d, day: day) }
                }
            }
            let planned = todos.filter { t in t.day.map { $0 >= day && $0 < next } ?? false }.sorted(by: dayOrder)
            todoCount += planned.count
            if planned.isEmpty {
                lines.append("Todos: none")
            } else {
                let open = planned.filter { !$0.isDone }.count
                lines.append("Todos (\(open) open, \(planned.count - open) done):")
                lines += planned.map { todoLine($0, d, showDay: false) }
            }
        }

        if includesToday {
            let inbox = todos.filter { $0.day == nil && !$0.isDone }.count
            if inbox > 0 {
                lines.append("")
                lines.append("Inbox: \(plural(inbox, "open todo")) with no day (list_todos with day “inbox”).")
            }
        }
        let summary = "\(plural(count, "day")): \(plural(eventCount, "event")), \(plural(todoCount, "todo"))"
        return AgentToolResult(lines.joined(separator: "\n"), log: summary)
    }

    // MARK: - list_todos

    static func listTodos(_ ctx: AgentToolContext) throws -> AgentToolResult {
        let d = ctx.dates
        let status = ctx.string("status") ?? "open"
        let limit = try ctx.int("limit") ?? 100
        var todos = try allTodos(ctx)
        var filters: [String] = []

        switch status {
        case "done": todos = todos.filter(\.isDone)
        case "all": break
        default: todos = todos.filter { !$0.isDone }
        }
        if let list = ctx.string("list") {
            let area = try area(named: list, ctx)
            todos = todos.filter { $0.area?.id == area.id }
            filters.append("in \(area.name)")
        }
        if let dayText = ctx.string("day") {
            if dayText.lowercased() == "inbox" {
                todos = todos.filter { $0.day == nil }
                filters.append("in the inbox")
            } else {
                let day = try d.day(dayText)
                let next = d.addingDays(1, to: day)
                todos = todos.filter { t in t.day.map { $0 >= day && $0 < next } ?? false }
                filters.append("on \(d.dayLabel(day))")
            }
        }
        if let query = ctx.string("query") {
            todos = todos.filter {
                $0.title.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                    || $0.details.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
            filters.append("matching the query")
        }

        if status == "done" {
            todos.sort { ($0.doneAt ?? $0.updatedAt) > ($1.doneAt ?? $1.updatedAt) }
        } else {
            // By day, the inbox last; within a day, timed first.
            todos.sort { a, b in
                switch (a.day, b.day) {
                case let (x?, y?) where x != y: return x < y
                case (.some, nil): return true
                case (nil, .some): return false
                default: return dayOrder(a, b)
                }
            }
        }

        let shown = Array(todos.prefix(limit))
        let label = status == "all" ? "todo" : "\(status) todo"
        var head = plural(todos.count, label) + (filters.isEmpty ? "" : " " + filters.joined(separator: ", "))
        if shown.count < todos.count { head += " (showing \(shown.count); raise limit or filter for more)" }
        var lines = [head + (shown.isEmpty ? "." : ":")]
        lines += shown.map { todoLine($0, d, showDay: true) }
        if shown.contains(where: { !$0.details.isEmpty }) {
            lines.append("")
            lines.append("Details:")
            for t in shown where !t.details.isEmpty {
                lines.append("- \(t.id.uuidString): \(preview(t.details, max: 200))")
            }
        }
        return AgentToolResult(lines.joined(separator: "\n"), log: "\(plural(todos.count, "todo")) (\(status))")
    }

    // MARK: - create_todo / update_todo / delete_todo

    /// A time block's start: “HH:mm” on `day` (else today), or ISO 8601.
    /// `dayGiven` is the day the same call asked for, which an ISO start must agree with.
    private static func parseStart(_ text: String, day: Date?, dayGiven: Bool, _ d: AgentDates) throws -> Date {
        let m = try d.dateTime(text, defaultDay: day ?? d.today, argument: "start")
        if m.dateOnly {
            throw AgentToolError("“start” needs a time, like “14:00”. To plan a todo for a day without a time, use “day”.")
        }
        if dayGiven, !m.timeOnly, let day, !d.calendar.isDate(m.date, inSameDayAs: day) {
            throw AgentToolError("“start” is on another day than “day”. Pass just a time (“14:00”), or leave out “day”.")
        }
        return m.date
    }

    static func createTodo(_ ctx: AgentToolContext) throws -> AgentToolResult {
        let d = ctx.dates
        let title = try ctx.require("title")
        var day = try ctx.string("day").map { try d.day($0) }
        var start: Date?
        if let text = ctx.string("start") {
            let s = try parseStart(text, day: day, dayGiven: day != nil, d)
            start = s
            day = d.startOfDay(s)
        }
        let duration = try ctx.int("duration_minutes")
        if duration != nil, start == nil {
            throw AgentToolError("“duration_minutes” goes with “start”: a todo's time block needs a start.")
        }
        let area = try ctx.string("list").map { try self.area(named: $0, ctx) }
        let priority = try ctx.int("priority") ?? 0

        let siblings = try day.map { try DottStore.todos(for: $0, includeOverdue: false, in: ctx.context) } ?? DottStore.inbox(in: ctx.context)
        let todo = Todo(title: title, day: day, start: start, durationMinutes: start == nil ? nil : (duration ?? 30), area: area)
        todo.details = ctx.text("details") ?? ""
        todo.priority = priority
        todo.order = DottStore.nextOrder(siblings)
        todo.lastAgent = ctx.client
        ctx.context.insert(todo)
        try save(ctx)

        let text = "Created todo [id: \(todo.id.uuidString)]\n" + describe(todo, d)
        let when = day.map { " on \(d.isoDay($0))" } ?? " in the inbox"
        return AgentToolResult(text, log: "created todo (\(title.count) chars)\(when) \(todo.id.uuidString)")
    }

    static func updateTodo(_ ctx: AgentToolContext) throws -> AgentToolResult {
        let d = ctx.dates
        let todo = try findTodo(ctx)
        var changed: [String] = []

        // Everything is checked before anything changes, so a bad argument
        // leaves the todo as it was.
        var title: String?
        if ctx.has("title") {
            guard let t = ctx.string("title") else { throw AgentToolError("“title” can't be empty.") }
            title = t
        }
        var area: Area??
        if let list = ctx.text("list") {
            let name = list.trimmingCharacters(in: .whitespaces)
            area = .some(name.isEmpty ? nil : try self.area(named: name, ctx))
        }
        var day = todo.day
        var start = todo.start
        var duration = todo.durationMinutes
        var dayGiven = false
        if let text = ctx.text("day") {
            dayGiven = true
            if text.trimmingCharacters(in: .whitespaces).isEmpty {
                day = nil
                start = nil
                duration = nil
            } else {
                let newDay = try d.day(text)
                // A time block moves with its day.
                if let s = start, let old = day, newDay != old {
                    let comps = d.calendar.dateComponents([.hour, .minute], from: s)
                    start = d.calendar.date(bySettingHour: comps.hour ?? 0, minute: comps.minute ?? 0, second: 0, of: newDay)
                }
                day = newDay
            }
        }
        if let text = ctx.text("start") {
            if text.trimmingCharacters(in: .whitespaces).isEmpty {
                start = nil
                duration = nil
            } else {
                if dayGiven, day == nil {
                    throw AgentToolError("“day” \"\" moves the todo to the inbox, which has no times; leave out “start”.")
                }
                let s = try parseStart(text, day: day, dayGiven: dayGiven, d)
                start = s
                day = d.startOfDay(s)
                duration = duration ?? 30
            }
        }
        if let minutes = try ctx.int("duration_minutes") {
            guard start != nil else {
                throw AgentToolError("“duration_minutes” needs a time block: pass “start” too.")
            }
            duration = minutes
        }
        let priority = try ctx.int("priority")
        let done = ctx.bool("done")
        let details = ctx.text("details")

        // Apply.
        if let title, title != todo.title { todo.title = title; changed.append("title") }
        if let details, details != todo.details { todo.details = details; changed.append("details") }
        if let area, area?.id != todo.area?.id { todo.area = area; changed.append("list") }
        if day != todo.day { todo.day = day; changed.append("day") }
        if start != todo.start { todo.start = start; changed.append("time") }
        if duration != todo.durationMinutes { todo.durationMinutes = duration; if !changed.contains("time") { changed.append("time") } }
        if let priority, priority != todo.priority { todo.priority = priority; changed.append("priority") }
        if let done, done != todo.isDone { todo.setDone(done); changed.append(done ? "done" : "reopened") }

        guard !changed.isEmpty else {
            return AgentToolResult("Nothing changed [id: \(todo.id.uuidString)]\n" + describe(todo, d), log: "no change \(todo.id.uuidString)")
        }
        todo.lastAgent = ctx.client
        todo.updatedAt = Date()
        try save(ctx)
        let what = changed.joined(separator: ", ")
        return AgentToolResult("Updated todo (\(what)) [id: \(todo.id.uuidString)]\n" + describe(todo, d), log: "updated todo: \(what) \(todo.id.uuidString)")
    }

    static func deleteTodo(_ ctx: AgentToolContext) throws -> AgentToolResult {
        guard ctx.world.allowsDelete else { throw AgentToolError.deleteOff }
        let todo = try findTodo(ctx)
        let id = todo.id.uuidString
        let title = todo.title
        ctx.context.delete(todo)
        try save(ctx)
        return AgentToolResult("Deleted todo “\(title)” [id: \(id)].", log: "deleted todo \(id)")
    }
}
