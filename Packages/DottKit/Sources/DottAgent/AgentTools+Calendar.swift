import DottModel
import Foundation

/// The calendar tools, over `CalendarService` (EventKit: the calendars the
/// user set up on this Mac). Every one needs Calendar access; without it
/// the agent is told to ask the user to allow it in Dott.
extension AgentTools {
    static func requireCalendar(_ ctx: AgentToolContext) throws -> CalendarService {
        let calendar = ctx.world.calendar
        guard calendar.access == .granted else { throw AgentToolError.calendarOff }
        return calendar
    }

    /// CalendarService's errors, as agent-readable ones.
    static func calendarError(_ error: Error) -> Error {
        switch error {
        case CalendarError.noAccess: AgentToolError.calendarOff
        case let e as CalendarError: AgentToolError(e.errorDescription ?? "Calendar error.", log: "calendar error")
        case let e as AgentToolError: e
        default: AgentToolError("The calendar couldn't save the change: \((error as NSError).localizedDescription)", log: "calendar error")
        }
    }

    /// “- 10:00–11:00 Design review · Work · at Studio 2 [id: …]”, on `day`'s list.
    static func eventLine(_ e: DayEvent, _ d: AgentDates, day: Date) -> String {
        let dayEnd = d.addingDays(1, to: day)
        let when: String
        if e.isAllDay {
            let lastDay = d.startOfDay(max(e.start, e.end.addingTimeInterval(-1)))
            when = d.calendar.isDate(lastDay, inSameDayAs: e.start) ? "all day" : d.span(start: e.start, end: e.end, allDay: true)
        } else if e.start >= day, e.end <= dayEnd {
            when = "\(d.clock(e.start))–\(d.clock(e.end))"
        } else {
            when = d.span(start: e.start, end: e.end, allDay: false)
        }
        var parts = ["- \(when) \(e.title)"]
        if !e.calendarTitle.isEmpty { parts.append(e.calendarTitle) }
        if let location = e.location, !location.isEmpty { parts.append("at \(location)") }
        return parts.joined(separator: " · ") + " [id: \(e.id)]"
    }

    /// An event in full, for create_event and update_event.
    static func describe(_ e: DayEvent, _ d: AgentDates) -> String {
        var lines = ["- title: \(e.title)", "- when: \(d.span(start: e.start, end: e.end, allDay: e.isAllDay))"]
        if !e.calendarTitle.isEmpty { lines.append("- calendar: \(e.calendarTitle)") }
        if let location = e.location, !location.isEmpty { lines.append("- location: \(location)") }
        if let notes = e.notes, !notes.isEmpty { lines.append("- notes: \(notes)") }
        return lines.joined(separator: "\n")
    }

    // MARK: - Reading

    static func listCalendars(_ ctx: AgentToolContext) throws -> AgentToolResult {
        let calendars = try requireCalendar(ctx).calendars()
        var lines = [calendars.isEmpty ? "No calendars." : "\(plural(calendars.count, "calendar")):"]
        for c in calendars.sorted(by: { ($0.source, $0.title) < ($1.source, $1.title) }) {
            var parts = ["- \(c.title)"]
            if !c.source.isEmpty { parts.append(c.source) }
            parts.append(c.colorHex)
            parts.append(c.allowsModifications ? "can add events" : "read-only")
            lines.append(parts.joined(separator: " · ") + " [id: \(c.id)]")
        }
        return AgentToolResult(lines.joined(separator: "\n"), log: plural(calendars.count, "calendar"))
    }

    static func listEvents(_ ctx: AgentToolContext) throws -> AgentToolResult {
        let calendar = try requireCalendar(ctx)
        let d = ctx.dates
        let from = try ctx.string("from").map { try d.day($0, argument: "from") } ?? d.today
        let end: Date
        if let to = ctx.string("to") {
            let last = try d.day(to, argument: "to")
            guard last >= from else { throw AgentToolError("“to” is before “from”.") }
            end = d.addingDays(1, to: last)
            let span = d.calendar.dateComponents([.day], from: from, to: end).day ?? 0
            guard span <= 62 else { throw AgentToolError("That's \(span) days; list at most 62 at a time.") }
        } else {
            end = d.addingDays(try ctx.int("days") ?? 7, to: from)
        }

        var events = calendar.events(from: from, to: end)
        if let wanted = ctx.string("calendar") {
            let matches: (String, String) -> Bool = { id, title in
                id == wanted || title.caseInsensitiveCompare(wanted) == .orderedSame
            }
            let known = calendar.calendars().contains { matches($0.id, $0.title) }
            events = events.filter { matches($0.calendarID, $0.calendarTitle) }
            if !known, events.isEmpty {
                let names = calendar.calendars().map(\.title).sorted().joined(separator: ", ")
                throw AgentToolError("No calendar named “\(wanted)”. Calendars: \(names).", log: "no such calendar")
            }
        }

        let lastDay = d.addingDays(-1, to: end)
        var lines = ["\(plural(events.count, "event")) from \(d.dayLabel(from)) to \(d.dayLabel(lastDay)).", d.zoneLine(from)]
        // Under the day each starts on (or the first day, for one already under way).
        var day = from
        while day < end {
            let next = d.addingDays(1, to: day)
            let starting = events.filter { max($0.start, from) >= day && max($0.start, from) < next }
                .sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
            if !starting.isEmpty {
                lines.append("")
                lines.append("## \(d.heading(day))")
                lines += starting.map { eventLine($0, d, day: day) }
            }
            day = next
        }
        return AgentToolResult(lines.joined(separator: "\n"), log: plural(events.count, "event"))
    }

    // MARK: - Writing

    /// An all-day event's EventKit end: the last second of its last day.
    private static func allDayEnd(_ lastDay: Date, _ d: AgentDates) -> Date {
        d.addingDays(1, to: d.startOfDay(lastDay)).addingTimeInterval(-1)
    }

    /// Start, end and all-day for a new or moved event.
    private static func timing(_ ctx: AgentToolContext, start startText: String, base: DayEvent?) throws -> (start: Date, end: Date?, allDay: Bool) {
        let d = ctx.dates
        let defaultDay = base.map { d.startOfDay($0.start) } ?? d.today
        let m = try d.dateTime(startText, defaultDay: defaultDay, argument: "start")
        let allDay = ctx.bool("all_day") ?? m.dateOnly
        if allDay {
            let first = d.startOfDay(m.date)
            var last = first
            if let endText = ctx.string("end") {
                last = d.startOfDay(try d.dateTime(endText, defaultDay: first, argument: "end").date)
                guard last >= first else { throw AgentToolError("“end” is before “start”.") }
            } else if let minutes = try ctx.int("duration_minutes") {
                last = d.addingDays(max(0, (minutes - 1) / 1440), to: first)
            } else if let base, base.isAllDay, ctx.bool("all_day") == nil {
                // Moving an all-day event keeps how many days it lasts.
                let days = d.calendar.dateComponents([.day], from: d.startOfDay(base.start), to: d.startOfDay(max(base.start, base.end.addingTimeInterval(-1)))).day ?? 0
                last = d.addingDays(days, to: first)
            }
            return (first, allDayEnd(last, d), true)
        }
        if m.dateOnly {
            throw AgentToolError("“start” needs a time for an event that isn't all-day, like “2026-11-25T14:00” or “tomorrow 9:30”.")
        }
        return (m.date, try end(ctx, after: m.date), false)
    }

    /// The end from `end` or `duration_minutes`, if either was passed.
    private static func end(_ ctx: AgentToolContext, after start: Date) throws -> Date? {
        let d = ctx.dates
        if let endText = ctx.string("end") {
            let m = try d.dateTime(endText, defaultDay: d.startOfDay(start), argument: "end")
            guard !m.dateOnly else { throw AgentToolError("“end” needs a time, like “15:30”.") }
            guard m.date > start else { throw AgentToolError("“end” must be after “start”.") }
            return m.date
        }
        if let minutes = try ctx.int("duration_minutes") {
            return start.addingTimeInterval(TimeInterval(minutes * 60))
        }
        return nil
    }

    static func createEvent(_ ctx: AgentToolContext) throws -> AgentToolResult {
        let calendar = try requireCalendar(ctx)
        let d = ctx.dates
        let title = try ctx.require("title")
        let t = try timing(ctx, start: try ctx.require("start"), base: nil)
        let changes = CalendarService.EventChanges(
            title: title,
            start: t.start,
            end: t.end ?? t.start.addingTimeInterval(3600),
            isAllDay: t.allDay,
            location: ctx.string("location"),
            notes: ctx.string("notes"),
            calendarID: ctx.string("calendar")
        )
        let event: DayEvent
        do { event = try calendar.createEvent(changes) } catch { throw calendarError(error) }
        return AgentToolResult(
            "Created event [id: \(event.id)]\n" + describe(event, d),
            log: "created event (\(title.count) chars) on \(d.isoDay(event.start))"
        )
    }

    static func updateEvent(_ ctx: AgentToolContext) throws -> AgentToolResult {
        let calendar = try requireCalendar(ctx)
        let d = ctx.dates
        let id = try ctx.require("id")
        guard let existing = calendar.event(id: id) else {
            throw AgentToolError("No event with id “\(id)”. Get ids from get_agenda or list_events.", log: "no such event")
        }
        var changes = CalendarService.EventChanges()
        var changed: [String] = []
        if ctx.has("title") {
            guard let title = ctx.string("title") else { throw AgentToolError("“title” can't be empty.") }
            changes.title = title
            changed.append("title")
        }
        if let startText = ctx.string("start") {
            let t = try timing(ctx, start: startText, base: existing)
            changes.start = t.start
            changes.isAllDay = t.allDay
            // Without end or duration, a timed move keeps the length; one
            // that changes between all-day and timed gets an hour.
            changes.end = t.end ?? (t.allDay == existing.isAllDay ? nil : t.start.addingTimeInterval(3600))
            changed.append("time")
        } else if let allDay = ctx.bool("all_day"), allDay != existing.isAllDay {
            let day = d.startOfDay(existing.start)
            if allDay {
                changes.start = day
                changes.end = allDayEnd(day, d)
            } else {
                let start = d.calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day)!
                changes.start = start
                changes.end = try end(ctx, after: start) ?? start.addingTimeInterval(3600)
            }
            changes.isAllDay = allDay
            changed.append("time")
        } else if ctx.has("end") || ctx.has("duration_minutes") {
            guard !existing.isAllDay else {
                throw AgentToolError("For an all-day event, pass “start” (its first day) with “end” (its last day).")
            }
            changes.end = try end(ctx, after: existing.start)
            changed.append("time")
        }
        if let location = ctx.text("location") { changes.location = location.trimmingCharacters(in: .whitespaces); changed.append("location") }
        if let notes = ctx.text("notes") { changes.notes = notes; changed.append("notes") }
        if let cal = ctx.string("calendar") { changes.calendarID = cal; changed.append("calendar") }
        guard !changed.isEmpty else {
            return AgentToolResult("Nothing changed [id: \(existing.id)]\n" + describe(existing, d), log: "no change")
        }
        let event: DayEvent
        do { event = try calendar.updateEvent(id: id, changes) } catch { throw calendarError(error) }
        let what = changed.joined(separator: ", ")
        return AgentToolResult("Updated event (\(what)) [id: \(event.id)]\n" + describe(event, d), log: "updated event: \(what) on \(d.isoDay(event.start))")
    }

    static func deleteEvent(_ ctx: AgentToolContext) throws -> AgentToolResult {
        let calendar = try requireCalendar(ctx)
        guard ctx.world.allowsDelete else { throw AgentToolError.deleteOff }
        let id = try ctx.require("id")
        guard let existing = calendar.event(id: id) else {
            throw AgentToolError("No event with id “\(id)”. Get ids from get_agenda or list_events.", log: "no such event")
        }
        do { try calendar.deleteEvent(id: id) } catch { throw calendarError(error) }
        return AgentToolResult(
            "Deleted event “\(existing.title)” (\(ctx.dates.span(start: existing.start, end: existing.end, allDay: existing.isAllDay))).",
            log: "deleted event on \(ctx.dates.isoDay(existing.start))"
        )
    }
}
