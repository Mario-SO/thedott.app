import DottModel
import Foundation
import SwiftData
import Testing
@testable import DottAgent

/// The tools against an in-memory store with the sample week, "now" being
/// noon on Wednesday 2026-11-25, and the sample calendar.
@MainActor
struct ToolTests {
    private let d = AgentDates(now: testNow)

    // MARK: - Todos

    @Test func createTodoWithEverything() throws {
        let host = try TestHost()
        let r = host.call("create_todo", ["title": "Book a table", "details": "for four", "list": "personal", "day": "tomorrow", "start": "19:30", "duration_minutes": 45, "priority": 3])
        #expect(!r.isError, "\(r.text)")
        let todo = try #require(try host.todo(titled: "Book a table"))
        #expect(todo.lastAgent == "Claude Code")
        #expect(todo.area?.name == "Personal")
        #expect(todo.day == d.addingDays(1, to: d.today))
        #expect(todo.start.map(d.clock) == "19:30")
        #expect(todo.durationMinutes == 45)
        #expect(todo.priority == 3)
        #expect(todo.details == "for four")
        #expect(r.text.contains(todo.id.uuidString))
        #expect(r.text.contains("2026-11-26 (Thursday)"))
        #expect(r.text.contains("2026-11-26T19:30"))
        // The log never holds the title.
        let log = try #require(host.logs.last)
        #expect(log.ok && log.tool == "create_todo")
        #expect(log.detail.contains("created todo (12 chars)"))
        #expect(!log.detail.contains("Book"))
    }

    @Test func createTodoDefaultsAndErrors() throws {
        let host = try TestHost()
        #expect(!host.call("create_todo", ["title": "Someday thing"]).isError)
        let someday = try #require(try host.todo(titled: "Someday thing"))
        #expect(someday.day == nil && someday.start == nil && someday.area == nil)

        // An ISO start sets the day; a time block defaults to 30 minutes.
        #expect(!host.call("create_todo", ["title": "Call bank", "start": "2026-11-27T10:00"]).isError)
        let call = try #require(try host.todo(titled: "Call bank"))
        #expect(call.day == d.date("2026-11-27"))
        #expect(call.durationMinutes == 30)

        let noList = host.call("create_todo", ["title": "x", "list": "Garden"])
        #expect(noList.isError && noList.text.contains("Lists: Work, Personal, Lisbon"))
        #expect(host.logs.last?.detail == "no such list") // not the name
        #expect(host.call("create_todo", ["title": "x", "day": "someday"]).isError)
        #expect(host.call("create_todo", ["title": "x", "duration_minutes": 20]).isError)
        #expect(host.call("create_todo", ["title": "x", "day": "2026-11-27", "start": "2026-11-28T10:00"]).isError)
        #expect(host.call("create_todo", ["title": "   "]).isError)
        #expect(try host.todo(titled: "x") == nil)
    }

    @Test func listTodosFilters() throws {
        let host = try TestHost()
        let open = host.call("list_todos")
        #expect(open.text.hasPrefix("5 open todos:"), "\(open.text)")
        #expect(open.text.contains("Pack adapter (Type F)"))
        #expect(!open.text.contains("Send invoice to Acme"))
        #expect(open.text.contains("inbox (no day)"))

        let done = host.call("list_todos", ["status": "done"])
        #expect(done.text.hasPrefix("3 done todos:"))
        #expect(done.text.contains("- [x] Send invoice to Acme"))

        let work = host.call("list_todos", ["list": "WORK", "status": "all"])
        #expect(work.text.hasPrefix("3 todos in Work"))

        let inbox = host.call("list_todos", ["day": "inbox"])
        #expect(inbox.text.hasPrefix("1 open todo in the inbox"))

        let today = host.call("list_todos", ["day": "today", "query": "LENA"])
        #expect(today.text.contains("Review Lena's Figma comments"))
        #expect(today.text.hasPrefix("1 open todo"))

        let limited = host.call("list_todos", ["limit": 2])
        #expect(limited.text.contains("showing 2"))
    }

    @Test func updateTodo() throws {
        let host = try TestHost()
        let todo = try #require(try host.todo(titled: "Call mom"))
        let id = todo.id.uuidString
        #expect(todo.lastAgent == nil)

        let r = host.call("update_todo", ["id": id, "done": true])
        #expect(!r.isError)
        #expect(todo.isDone && todo.doneAt != nil)
        #expect(todo.lastAgent == "Claude Code")
        #expect(r.text.contains("Updated todo (done)"))

        // Moving the day keeps the time of day.
        #expect(!host.call("update_todo", ["id": id, "day": "2026-11-27", "done": false]).isError)
        #expect(todo.day == d.date("2026-11-27"))
        #expect(todo.start.map(d.clock) == "18:00")
        #expect(todo.start.map { d.isoDay($0) } == "2026-11-27")
        #expect(!todo.isDone)

        // Back to the inbox drops the time block.
        #expect(!host.call("update_todo", ["id": id, "day": ""]).isError)
        #expect(todo.day == nil && todo.start == nil && todo.durationMinutes == nil)

        // A bad argument changes nothing.
        let bad = host.call("update_todo", ["id": id, "title": "Call dad", "list": "Nowhere"])
        #expect(bad.isError)
        #expect(todo.title == "Call mom")

        #expect(!host.call("update_todo", ["id": id, "list": "", "priority": 2, "start": "09:15"]).isError)
        #expect(todo.area == nil && todo.priority == 2)
        #expect(todo.day == d.today) // a time alone, with no day, is today
        #expect(todo.durationMinutes == 30)

        #expect(host.call("update_todo", ["id": UUID().uuidString, "done": true]).isError)
        #expect(host.call("update_todo", ["id": "not-a-uuid", "done": true]).isError)
        #expect(host.call("update_todo", ["id": id, "title": ""]).isError)
    }

    @Test func deleteIsOffUntilAllowed() throws {
        let host = try TestHost()
        let todo = try #require(try host.todo(titled: "Renew passport"))
        let id = todo.id.uuidString
        let refused = host.call("delete_todo", ["id": id])
        #expect(refused.isError)
        #expect(refused.text.contains("Let agents delete things"))
        #expect(try host.todo(titled: "Renew passport") != nil)

        host.allowsDelete = true
        let deleted = host.call("delete_todo", ["id": id])
        #expect(!deleted.isError, "\(deleted.text)")
        #expect(try host.todo(titled: "Renew passport") == nil)
        #expect(host.logs.last?.detail == "deleted todo \(id)")
    }

    // MARK: - Agenda

    @Test func agendaForToday() throws {
        let host = try TestHost()
        // Overdue: open from Monday.
        let old = Todo(title: "Expense report", day: d.date("2026-11-23"))
        host.context.insert(old)
        let r = host.call("get_agenda")
        #expect(!r.isError)
        #expect(r.text.hasPrefix("Agenda for Wednesday 2026-11-25 (today)."))
        #expect(r.text.contains("Times are local:"))
        #expect(r.text.contains("- 10:00–11:00 Design review w/ Lena · Work · at Studio 2 [id: s6]"))
        #expect(r.text.contains("Events (6):"))
        #expect(r.text.contains("Todos (4 open, 3 done):"))
        #expect(r.text.contains("- [x] 09:00 Send invoice to Acme · Work"))
        #expect(r.text.contains("Overdue, open from earlier days (1):"))
        #expect(r.text.contains("Expense report · 2026-11-23 (Monday)"))
        #expect(r.text.contains("Inbox: 1 open todo"))
        #expect(host.logs.last?.detail == "1 day: 6 events, 7 todos")
    }

    @Test func agendaOverSeveralDays() throws {
        let host = try TestHost()
        let r = host.call("get_agenda", ["date": "2026-11-26", "days": 2])
        #expect(r.text.hasPrefix("Agenda for 2026-11-26 (Thursday) – 2026-11-27 (Friday)."))
        #expect(r.text.contains("## Thursday 2026-11-26 (tomorrow)"))
        #expect(r.text.contains("- all day Thanksgiving · Holidays [id: s11]"))
        #expect(r.text.contains("Flight to Lisbon"))
        #expect(!r.text.contains("Overdue")) // today isn't in the range
        #expect(r.text.contains("Todos: none"))
    }

    // MARK: - Notes and lists

    @Test func notes() throws {
        let host = try TestHost()
        let created = host.call("create_note", ["title": "Meeting notes", "body": "Agreed on scope.", "list": "work", "pinned": true])
        #expect(!created.isError, "\(created.text)")
        let note = try #require(try host.note(titled: "Meeting notes"))
        #expect(note.lastAgent == "Claude Code" && note.pinned && note.area?.name == "Work")
        #expect(created.text.contains(note.id.uuidString))
        #expect(host.logs.last?.detail.contains("Agreed") == false)

        let listed = host.call("list_notes", ["query": "scope"])
        #expect(listed.text.hasPrefix("1 note matching the query:"))
        #expect(listed.text.contains("Agreed on scope."))

        let all = host.call("list_notes")
        #expect(all.text.hasPrefix("5 notes:"))

        let read = host.call("read_note", ["id": note.id.uuidString])
        #expect(read.text.hasPrefix("# Meeting notes\n"))
        #expect(read.text.hasSuffix("Agreed on scope."))

        #expect(!host.call("update_note", ["id": note.id.uuidString, "append": "- Ship Friday"]).isError)
        #expect(note.body == "Agreed on scope.\n- Ship Friday")
        #expect(host.call("update_note", ["id": note.id.uuidString, "body": "x", "append": "y"]).isError)
        #expect(!host.call("update_note", ["id": note.id.uuidString, "title": "Kickoff", "pinned": false, "list": ""]).isError)
        #expect(note.title == "Kickoff" && !note.pinned && note.area == nil)

        let lisbon = try #require(try host.note(titled: "Lisbon trip ideas"))
        #expect(!host.call("update_note", ["id": lisbon.id.uuidString, "append": "- Time Out Market"]).isError)
        #expect(lisbon.lastAgent == "Claude Code")
        #expect(lisbon.body.hasSuffix("graça\n- Time Out Market") || lisbon.body.hasSuffix("Graça\n- Time Out Market"))

        #expect(host.call("delete_note", ["id": note.id.uuidString]).isError)
        host.allowsDelete = true
        #expect(!host.call("delete_note", ["id": note.id.uuidString]).isError)
        #expect(try host.note(titled: "Kickoff") == nil)
    }

    @Test func lists() throws {
        let host = try TestHost()
        let listed = host.call("list_lists")
        #expect(listed.text.hasPrefix("3 lists:"))
        #expect(listed.text.contains("- Work · cobalt · briefcase · 2 open todos · 1 note"))
        #expect(listed.text.contains("Inbox (todos with no day): 1 open todo."))

        let created = host.call("create_list", ["name": "Garden", "color": "green", "symbol": "leaf"])
        #expect(!created.isError, "\(created.text)")
        let area = try #require(try DottStore.area(named: "garden", in: host.context))
        #expect(area.colorName == "green" && area.symbol == "leaf" && area.order == 4)

        #expect(host.call("create_list", ["name": "work"]).isError)
        #expect(host.call("create_list", ["name": "Odd", "symbol": "not.a.real.symbol.at.all"]).isError)
        #expect(!host.call("create_todo", ["title": "Plant tulips", "list": "Garden"]).isError)
    }

    // MARK: - Calendar

    @Test func calendarReads() throws {
        let host = try TestHost()
        let events = host.call("list_events", ["from": "2026-11-27", "days": 3])
        #expect(!events.isError)
        #expect(events.text.hasPrefix("3 events from 2026-11-27 (Friday) to 2026-11-29 (Sunday)."))
        #expect(events.text.contains("## Friday 2026-11-27"))
        #expect(events.text.contains("- 09:15–12:00 Flight to Lisbon · Travel · at TP 1351 [id: s12]"))

        let travel = host.call("list_events", ["from": "2026-11-23", "to": "2026-11-29", "calendar": "travel"])
        #expect(travel.text.hasPrefix("2 events"))
        #expect(host.call("list_events", ["calendar": "Nope"]).isError)
        #expect(host.call("list_events", ["from": "2026-11-27", "to": "2026-11-26"]).isError)

        let calendars = host.call("list_calendars")
        #expect(calendars.text.contains("can add events"))
    }

    @Test func calendarToolsSayToAllowAccessWithoutIt() throws {
        let calendar = CalendarService()
        guard calendar.access != .granted else { return } // only meaningful where the test runner has no access
        let host = try TestHost(calendar: calendar)
        for (tool, args) in [("list_events", [:]), ("create_event", ["title": "x", "start": "today 10:00"]), ("list_calendars", [:])] as [(String, [String: Any])] {
            let r = host.call(tool, args)
            #expect(r.isError)
            #expect(r.text.contains("allow Calendar access"))
        }
        let agenda = host.call("get_agenda")
        #expect(!agenda.isError)
        #expect(agenda.text.contains("Calendar events aren't included"))
    }

    @Test func deletingEventsIsGatedToo() throws {
        let host = try TestHost()
        let r = host.call("delete_event", ["id": "s6"])
        #expect(r.isError && r.text.contains("Let agents delete things"))
    }

    // MARK: - Dates

    @Test func parsesAndFormatsDates() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Lisbon")!
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 12))!
        let d = AgentDates(calendar: cal, now: now)
        #expect(d.isoDay(try d.day("today")) == "2026-11-25")
        #expect(d.isoDay(try d.day("Tomorrow")) == "2026-11-26")
        #expect(d.isoDay(try d.day("2026-12-01")) == "2026-12-01")
        #expect(d.isoDay(try d.day("2026-12-01T23:30")) == "2026-12-01")
        #expect(throws: AgentToolError.self) { try d.day("2026-02-30") }
        #expect(throws: AgentToolError.self) { try d.day("14:00") }
        #expect(throws: AgentToolError.self) { try d.day("next week") }

        let base = try d.day("today")
        #expect(d.iso(try d.dateTime("14:05", defaultDay: base, argument: "s").date) == "2026-11-25T14:05+00:00")
        #expect(d.iso(try d.dateTime("tomorrow 9:30", defaultDay: base, argument: "s").date) == "2026-11-26T09:30+00:00")
        #expect(d.iso(try d.dateTime("2026-11-25 08:00", defaultDay: base, argument: "s").date) == "2026-11-25T08:00+00:00")
        #expect(d.iso(try d.dateTime("2026-11-25T15:00+01:00", defaultDay: base, argument: "s").date) == "2026-11-25T14:00+00:00")
        #expect(d.iso(try d.dateTime("2026-11-25T15:00:00.000Z", defaultDay: base, argument: "s").date) == "2026-11-25T15:00+00:00")
        #expect(d.iso(try d.dateTime("2026-07-01T10:00", defaultDay: base, argument: "s").date) == "2026-07-01T10:00+01:00") // summer time
        #expect(try d.dateTime("2026-11-30", defaultDay: base, argument: "s").dateOnly)
        #expect(throws: AgentToolError.self) { try d.dateTime("25:00", defaultDay: base, argument: "s") }
        #expect(throws: AgentToolError.self) { try d.dateTime("soon", defaultDay: base, argument: "s") }

        #expect(d.moment(now) == "2026-11-25T12:00+00:00 (Wednesday)")
        #expect(d.heading(base) == "Wednesday 2026-11-25 (today)")
        let allDayStart = try d.day("2026-11-26")
        #expect(d.span(start: allDayStart, end: d.addingDays(1, to: allDayStart), allDay: true) == "2026-11-26 (Thursday), all day")
        #expect(d.span(start: allDayStart.addingTimeInterval(3600 * 10), end: allDayStart.addingTimeInterval(3600 * 11), allDay: false) == "2026-11-26T10:00+00:00 (Thursday) – 11:00")
    }
}
