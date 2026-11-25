import EventKit
import Foundation
import Observation

/// An event as screens and agents see it, decoupled from EventKit so previews
/// and tests can make them without a calendar database.
public struct DayEvent: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var calendarID: String
    public var calendarTitle: String
    /// sRGB hex like "#3D7BFF".
    public var colorHex: String
    public var location: String?
    public var notes: String?

    public init(id: String, title: String, start: Date, end: Date, isAllDay: Bool = false, calendarID: String = "", calendarTitle: String = "", colorHex: String = "#3D7BFF", location: String? = nil, notes: String? = nil) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.calendarID = calendarID
        self.calendarTitle = calendarTitle
        self.colorHex = colorHex
        self.location = location
        self.notes = notes
    }

    public var durationMinutes: Int { max(0, Int(end.timeIntervalSince(start) / 60)) }
}

public struct DayCalendar: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var colorHex: String
    public var source: String
    public var allowsModifications: Bool
}

public enum CalendarError: LocalizedError {
    case noAccess
    case notFound(String)
    case readOnly(String)
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .noAccess: "Dott doesn't have access to your calendars. Allow it in System Settings ▸ Privacy & Security ▸ Calendars."
        case .notFound(let what): "No \(what) found."
        case .readOnly(let title): "The calendar “\(title)” is read-only."
        case .invalid(let why): why
        }
    }
}

/// Events come from the system calendar database (EventKit), which already
/// includes the iCloud, Google and Exchange accounts set up on the device.
@MainActor
@Observable
public final class CalendarService {
    public enum Access: Sendable { case unknown, granted, denied }

    public private(set) var access: Access = .unknown
    /// Bumped whenever the calendar database changes, so views re-query.
    public private(set) var revision = 0

    /// Sample events used when there's no store (previews, screenshots).
    private let samples: [DayEvent]?
    private let store: EKEventStore?
    @ObservationIgnored nonisolated(unsafe) private var observer: (any NSObjectProtocol)?

    public init() {
        let store = EKEventStore()
        self.store = store
        self.samples = nil
        access = Self.currentAccess()
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.revision += 1 }
        }
    }

    /// A service with fixed events and no EventKit, for previews.
    public init(samples: [DayEvent]) {
        self.store = nil
        self.samples = samples
        self.access = .granted
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private static func currentAccess() -> Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted
        case .notDetermined: .unknown
        default: .denied
        }
    }

    public func requestAccess() async {
        guard let store else { return }
        do {
            let granted = try await store.requestFullAccessToEvents()
            access = granted ? .granted : .denied
        } catch {
            access = .denied
        }
        revision += 1
    }

    // MARK: Reading

    public func calendars() -> [DayCalendar] {
        if samples != nil {
            return [DayCalendar(id: "sample", title: "Calendar", colorHex: "#3D7BFF", source: "Sample", allowsModifications: true)]
        }
        guard let store, access == .granted else { return [] }
        return store.calendars(for: .event).map(Self.snapshot)
    }

    public func events(from start: Date, to end: Date) -> [DayEvent] {
        if let samples {
            return samples.filter { $0.end > start && $0.start < end }.sorted { $0.start < $1.start }
        }
        guard let store, access == .granted else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .map(Self.snapshot)
    }

    public func events(on day: Date) -> [DayEvent] {
        let start = Calendar.current.startOfDay(for: day)
        return events(from: start, to: Calendar.current.date(byAdding: .day, value: 1, to: start)!)
    }

    public func event(id: String) -> DayEvent? {
        if let samples { return samples.first { $0.id == id } }
        guard let store, access == .granted, let ek = store.event(withIdentifier: id) else { return nil }
        return Self.snapshot(ek)
    }

    // MARK: Writing

    public struct EventChanges: Sendable {
        public var title: String?
        public var start: Date?
        public var end: Date?
        public var isAllDay: Bool?
        public var location: String?
        public var notes: String?
        public var calendarID: String?
        public init(title: String? = nil, start: Date? = nil, end: Date? = nil, isAllDay: Bool? = nil, location: String? = nil, notes: String? = nil, calendarID: String? = nil) {
            self.title = title; self.start = start; self.end = end; self.isAllDay = isAllDay
            self.location = location; self.notes = notes; self.calendarID = calendarID
        }
    }

    @discardableResult
    public func createEvent(_ changes: EventChanges) throws -> DayEvent {
        guard let store, access == .granted else { throw CalendarError.noAccess }
        guard let title = changes.title, !title.isEmpty else { throw CalendarError.invalid("An event needs a title.") }
        guard let start = changes.start else { throw CalendarError.invalid("An event needs a start.") }
        let ek = EKEvent(eventStore: store)
        ek.title = title
        ek.startDate = start
        ek.endDate = changes.end ?? start.addingTimeInterval(3600)
        ek.isAllDay = changes.isAllDay ?? false
        ek.location = changes.location
        ek.notes = changes.notes
        ek.calendar = try calendar(changes.calendarID) ?? store.defaultCalendarForNewEvents
        guard ek.calendar != nil else { throw CalendarError.notFound("writable calendar") }
        try store.save(ek, span: .thisEvent, commit: true)
        return Self.snapshot(ek)
    }

    @discardableResult
    public func updateEvent(id: String, _ changes: EventChanges) throws -> DayEvent {
        guard let store, access == .granted else { throw CalendarError.noAccess }
        guard let ek = store.event(withIdentifier: id) else { throw CalendarError.notFound("event with id \(id)") }
        guard ek.calendar.allowsContentModifications else { throw CalendarError.readOnly(ek.calendar.title) }
        if let v = changes.title { ek.title = v }
        if let v = changes.start {
            let length = ek.endDate.timeIntervalSince(ek.startDate)
            ek.startDate = v
            if changes.end == nil { ek.endDate = v.addingTimeInterval(length) }
        }
        if let v = changes.end { ek.endDate = v }
        if let v = changes.isAllDay { ek.isAllDay = v }
        if let v = changes.location { ek.location = v.isEmpty ? nil : v }
        if let v = changes.notes { ek.notes = v.isEmpty ? nil : v }
        if let cal = try calendar(changes.calendarID) { ek.calendar = cal }
        try store.save(ek, span: .thisEvent, commit: true)
        return Self.snapshot(ek)
    }

    public func deleteEvent(id: String) throws {
        guard let store, access == .granted else { throw CalendarError.noAccess }
        guard let ek = store.event(withIdentifier: id) else { throw CalendarError.notFound("event with id \(id)") }
        guard ek.calendar.allowsContentModifications else { throw CalendarError.readOnly(ek.calendar.title) }
        try store.remove(ek, span: .thisEvent, commit: true)
    }

    private func calendar(_ id: String?) throws -> EKCalendar? {
        guard let id, let store else { return nil }
        if let cal = store.calendar(withIdentifier: id) {
            guard cal.allowsContentModifications else { throw CalendarError.readOnly(cal.title) }
            return cal
        }
        // Accept a calendar title too ("Work"), case-insensitively.
        if let cal = store.calendars(for: .event).first(where: { $0.title.caseInsensitiveCompare(id) == .orderedSame }) {
            guard cal.allowsContentModifications else { throw CalendarError.readOnly(cal.title) }
            return cal
        }
        throw CalendarError.notFound("calendar “\(id)”")
    }

    // MARK: Snapshots

    private static func snapshot(_ ek: EKEvent) -> DayEvent {
        DayEvent(
            id: ek.eventIdentifier ?? ek.calendarItemIdentifier,
            title: ek.title ?? "",
            start: ek.startDate,
            end: ek.endDate,
            isAllDay: ek.isAllDay,
            calendarID: ek.calendar?.calendarIdentifier ?? "",
            calendarTitle: ek.calendar?.title ?? "",
            colorHex: hex(ek.calendar?.cgColor),
            location: ek.location,
            notes: ek.notes
        )
    }

    private static func snapshot(_ cal: EKCalendar) -> DayCalendar {
        DayCalendar(id: cal.calendarIdentifier, title: cal.title, colorHex: hex(cal.cgColor), source: cal.source?.title ?? "", allowsModifications: cal.allowsContentModifications)
    }

    static func hex(_ color: CGColor?) -> String {
        guard let color,
              let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let c = color.converted(to: srgb, intent: .defaultIntent, options: nil),
              let comps = c.components, comps.count >= 3 else { return "#3D7BFF" }
        let r = Int((comps[0] * 255).rounded()), g = Int((comps[1] * 255).rounded()), b = Int((comps[2] * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
