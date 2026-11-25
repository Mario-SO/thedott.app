import DottModel
import Foundation

/// Something with a time span on the grid: an event or a scheduled todo.
struct TimedItem: Identifiable {
    enum Kind {
        case event(DayEvent)
        case todo(Todo)
    }

    var id: String
    var start: Date
    var end: Date
    var kind: Kind

    init(_ event: DayEvent) {
        id = "e-\(event.id)"
        start = event.start
        end = event.end
        kind = .event(event)
    }

    init?(_ todo: Todo) {
        guard let start = todo.start, let end = todo.end else { return nil }
        id = "t-\(todo.id.uuidString)"
        self.start = start
        self.end = end
        kind = .todo(todo)
    }
}

/// An item placed in a day column: minutes from midnight, and which of the
/// side-by-side sub-columns it takes when it overlaps others.
struct PlacedItem: Identifiable {
    var item: TimedItem
    var column: Int
    var columns: Int
    var topMinutes: Double
    var lengthMinutes: Double
    var id: String { item.id }
}

enum TimeLayout {
    /// Short items are drawn at least this tall, and laid out as if they were.
    static let minimumMinutes: Double = 22

    /// Classic calendar packing: items that overlap (transitively) form a
    /// cluster; each takes the first free sub-column, and every item in the
    /// cluster shares the cluster's column count.
    static func place(_ items: [TimedItem], on day: Date) -> [PlacedItem] {
        let dayStart = CalMath.day(day)
        let spans: [(item: TimedItem, top: Double, bottom: Double)] = items.compactMap { item in
            let top = max(0, CalMath.minutes(item.start, since: dayStart))
            let rawBottom = min(24 * 60, CalMath.minutes(item.end, since: dayStart))
            guard top < 24 * 60, rawBottom > 0 || item.start >= dayStart else { return nil }
            let bottom = min(24 * 60, max(rawBottom, top + minimumMinutes))
            return (item, top, bottom)
        }
        .sorted { a, b in
            a.top != b.top ? a.top < b.top : (a.bottom - a.top) > (b.bottom - b.top)
        }

        var placed: [PlacedItem] = []
        var cluster: [(item: TimedItem, column: Int, top: Double, bottom: Double)] = []
        var columnEnds: [Double] = []
        var clusterEnd = -Double.infinity

        func flush() {
            let count = max(1, columnEnds.count)
            for c in cluster {
                placed.append(PlacedItem(item: c.item, column: c.column, columns: count, topMinutes: c.top, lengthMinutes: c.bottom - c.top))
            }
            cluster.removeAll()
            columnEnds.removeAll()
        }

        for span in spans {
            if span.top >= clusterEnd {
                flush()
                clusterEnd = span.bottom
            } else {
                clusterEnd = max(clusterEnd, span.bottom)
            }
            if let free = columnEnds.firstIndex(where: { $0 <= span.top }) {
                columnEnds[free] = span.bottom
                cluster.append((span.item, free, span.top, span.bottom))
            } else {
                columnEnds.append(span.bottom)
                cluster.append((span.item, columnEnds.count - 1, span.top, span.bottom))
            }
        }
        flush()
        return placed
    }

    /// Lanes for banners (all-day events) across a row of `days`: each banner
    /// gets the first lane where its day span is free.
    static func lanes(_ banners: [DayEvent], across days: [Date]) -> [(event: DayEvent, first: Int, last: Int, lane: Int)] {
        guard let firstDay = days.first else { return [] }
        let lastIndex = days.count - 1
        var laneEnds: [Int] = []
        var result: [(event: DayEvent, first: Int, last: Int, lane: Int)] = []
        let sorted = banners.sorted { a, b in
            a.start != b.start ? a.start < b.start : a.durationMinutes > b.durationMinutes
        }
        for event in sorted {
            let startIndex = Calendar.current.dateComponents([.day], from: firstDay, to: CalMath.day(event.start)).day ?? 0
            // An all-day event ends at midnight: its last day is the one before.
            let endIndex = Calendar.current.dateComponents([.day], from: firstDay, to: CalMath.day(event.end.addingTimeInterval(-1))).day ?? 0
            let first = max(0, startIndex), last = min(lastIndex, endIndex)
            guard first <= last else { continue }
            if let lane = laneEnds.firstIndex(where: { $0 < first }) {
                laneEnds[lane] = last
                result.append((event, first, last, lane))
            } else {
                laneEnds.append(last)
                result.append((event, first, last, laneEnds.count - 1))
            }
        }
        return result
    }
}
