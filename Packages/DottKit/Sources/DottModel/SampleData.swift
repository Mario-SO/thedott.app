import Foundation
import SwiftData

/// The mockups' week (Wed 25 Nov 2026), for previews, screenshots and a first-run demo.
public enum SampleData {
    public static var referenceDay: Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 25))!
    }

    static func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    public static let events: [DayEvent] = [
        DayEvent(id: "s1", title: "Standup", start: at(23, 9, 30), end: at(23, 9, 45), calendarTitle: "Work", colorHex: "#3D7BFF"),
        DayEvent(id: "s2", title: "1:1 w/ Priya", start: at(23, 15), end: at(23, 15, 45), calendarTitle: "Work", colorHex: "#3D7BFF"),
        DayEvent(id: "s3", title: "Dentist", start: at(24, 9), end: at(24, 10), calendarTitle: "Health", colorHex: "#A855F7"),
        DayEvent(id: "s4", title: "Ship v2.3", start: at(24, 15, 30), end: at(24, 16, 30), calendarTitle: "Work", colorHex: "#FF4D3D"),
        DayEvent(id: "s5", title: "Morning pages", start: at(25, 8, 30), end: at(25, 9), calendarTitle: "Personal", colorHex: "#22C55E"),
        DayEvent(id: "s6", title: "Design review w/ Lena", start: at(25, 10), end: at(25, 11), calendarTitle: "Work", colorHex: "#3D7BFF", location: "Studio 2"),
        DayEvent(id: "s7", title: "Lunch with Sam", start: at(25, 12, 30), end: at(25, 13, 30), calendarTitle: "Personal", colorHex: "#22C55E", location: "Little Bird Café"),
        DayEvent(id: "s8", title: "Onboarding flow workshop", start: at(25, 14), end: at(25, 16), calendarTitle: "Work", colorHex: "#3D7BFF", location: "Studio 2"),
        DayEvent(id: "s9", title: "Yoga", start: at(25, 16, 30), end: at(25, 17, 30), calendarTitle: "Health", colorHex: "#A855F7", location: "Studio Prana"),
        DayEvent(id: "s10", title: "Dinner at Casa Amélia", start: at(25, 19, 30), end: at(25, 21), calendarTitle: "Personal", colorHex: "#22C55E"),
        DayEvent(id: "s11", title: "Thanksgiving", start: at(26, 0), end: at(27, 0), isAllDay: true, calendarTitle: "Holidays", colorHex: "#FFB020"),
        DayEvent(id: "s12", title: "Flight to Lisbon", start: at(27, 9, 15), end: at(27, 12), calendarTitle: "Travel", colorHex: "#FFB020", location: "TP 1351"),
        DayEvent(id: "s13", title: "Farmers market", start: at(28, 9, 30), end: at(28, 11), calendarTitle: "Personal", colorHex: "#22C55E"),
        DayEvent(id: "s14", title: "Alfama walk", start: at(29, 10), end: at(29, 12, 30), calendarTitle: "Travel", colorHex: "#FFB020"),
    ]

    /// Inserts the sample lists, todos and notes. Call only on an empty store.
    @MainActor
    public static func seed(_ context: ModelContext, day: Date = referenceDay) {
        let work = Area(name: "Work", colorName: "cobalt", symbol: "briefcase", order: 1)
        let personal = Area(name: "Personal", colorName: "green", symbol: "house", order: 2)
        let lisbon = Area(name: "Lisbon", colorName: "amber", symbol: "airplane", order: 3)
        [work, personal, lisbon].forEach(context.insert)

        let todos: [(String, Area?, Bool, Int?)] = [
            ("Send invoice to Acme", work, true, 9),
            ("Review Lena's Figma comments", work, false, 11),
            ("Draft Q1 roadmap", work, false, nil),
            ("Buy oat milk", personal, true, 13),
            ("Call mom", personal, false, 18),
            ("Book flights to Lisbon", lisbon, true, 16),
            ("Renew passport", lisbon, false, nil),
        ]
        for (i, t) in todos.enumerated() {
            let start = t.3.map { Calendar.current.date(bySettingHour: $0, minute: 0, second: 0, of: day)! }
            let todo = Todo(title: t.0, day: day, start: start, area: t.1)
            todo.order = Double(i)
            if t.2 { todo.setDone(true) }
            context.insert(todo)
        }
        context.insert(Todo(title: "Pack adapter (Type F)", area: lisbon))

        context.insert(Note(title: "Lisbon trip ideas", body: """
        Three slow days, no itinerary. Mornings for wandering, afternoons for a bench with a view, evenings for whatever smells good.

        ## See
        - Alfama walk — Sunday morning, get lost on purpose
        - Miradouro da Senhora do Monte at sunset
        - Tram 28, early — before the crowds

        ## Eat
        - Pastéis de nata, still warm
        - Bifanas at a tiny tasca in Graça
        """, area: lisbon, pinned: true))
        context.insert(Note(title: "Product principles", body: """
        1. Calm is a feature. Nothing should shout for attention.
        2. Content first. Controls are glass.
        3. One gesture, one meaning.
        """, area: work))
        context.insert(Note(title: "Reading list", body: "- The Design of Everyday Things\n- Four Thousand Weeks", area: personal))
        context.insert(Note(title: "Gift ideas", body: "Mom — a good pan. Sam — film camera?", area: personal))
    }
}
