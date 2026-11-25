import Foundation
import Observation

/// Where the user is: the selected section and day. Shared by every screen.
@MainActor
@Observable
final class AppModel {
    enum Section: Hashable {
        case today
        case calendar
        case notes
        case inbox
        case area(UUID)
    }

    enum CalendarMode: String, CaseIterable, Identifiable {
        case day = "Day", week = "Week", month = "Month"
        var id: String { rawValue }
    }

    var section: Section? = .today
    /// The day screens are looking at (start of day).
    var day: Date = Calendar.current.startOfDay(for: Date())
    var calendarMode: CalendarMode = .week
    /// The note open in the editor.
    var selectedNoteID: UUID?

    func go(toDay date: Date) {
        day = Calendar.current.startOfDay(for: date)
    }

    func shiftDay(by days: Int) {
        go(toDay: Calendar.current.date(byAdding: .day, value: days, to: day) ?? day)
    }

    func shift(by mode: CalendarMode, forward: Bool) {
        let sign = forward ? 1 : -1
        let component: Calendar.Component = switch mode {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
        go(toDay: Calendar.current.date(byAdding: component, value: sign, to: day) ?? day)
    }
}
