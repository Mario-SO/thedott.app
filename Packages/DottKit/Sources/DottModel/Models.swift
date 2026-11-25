import Foundation
import SwiftData

// CloudKit-compatible SwiftData models: every stored property has a default or
// is optional, relationships are optional, and nothing is `.unique` (CloudKit
// can't enforce uniqueness). `id` is a stable UUID used by agents and links.

/// A list that groups todos and notes ("Work", "Personal", "Lisbon ✈︎").
/// Named `Area` in code so it never collides with SwiftUI's `List`.
@Model
public final class Area {
    public var id: UUID = UUID()
    public var name: String = ""
    /// One of `DottPalette` names: cobalt, green, violet, amber, red, graphite.
    public var colorName: String = "cobalt"
    /// SF Symbol name.
    public var symbol: String = "list.bullet"
    public var order: Double = 0
    public var createdAt: Date = Date()

    @Relationship(deleteRule: .nullify, inverse: \Todo.area)
    public var todos: [Todo]? = []
    @Relationship(deleteRule: .nullify, inverse: \Note.area)
    public var notes: [Note]? = []

    public init(name: String, colorName: String = "cobalt", symbol: String = "list.bullet", order: Double = 0) {
        self.name = name
        self.colorName = colorName
        self.symbol = symbol
        self.order = order
    }
}

@Model
public final class Todo {
    public var id: UUID = UUID()
    public var title: String = ""
    public var details: String = ""
    public var isDone: Bool = false
    public var doneAt: Date?
    /// The day it's planned for (start of day, local time). Nil = someday / inbox.
    public var day: Date?
    /// A time block on that day, when it's been dragged onto the calendar.
    public var start: Date?
    public var durationMinutes: Int?
    /// 0 none, 1 low, 2 medium, 3 high.
    public var priority: Int = 0
    public var order: Double = 0
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    public var area: Area?
    /// Display name of the agent that last created or changed it ("Claude Code"); nil once the user edits it.
    public var lastAgent: String?

    public init(title: String, day: Date? = nil, start: Date? = nil, durationMinutes: Int? = nil, area: Area? = nil) {
        self.title = title
        self.day = day.map { Calendar.current.startOfDay(for: $0) }
        self.start = start
        self.durationMinutes = durationMinutes
        self.area = area
    }

    public func setDone(_ done: Bool) {
        isDone = done
        doneAt = done ? Date() : nil
        updatedAt = Date()
    }
}

@Model
public final class Note {
    public var id: UUID = UUID()
    public var title: String = ""
    /// Markdown-ish plain text.
    public var body: String = ""
    public var pinned: Bool = false
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    public var area: Area?
    public var lastAgent: String?
    /// User-placed decorations (washi tape, stickers, ink marks), JSON-encoded `[Decoration]`.
    public var decorationsData: Data?

    public init(title: String, body: String = "", area: Area? = nil, pinned: Bool = false) {
        self.title = title
        self.body = body
        self.area = area
        self.pinned = pinned
    }

    public var decorations: [Decoration] {
        get { decorationsData.flatMap { try? JSONDecoder().decode([Decoration].self, from: $0) } ?? [] }
        set { decorationsData = try? JSONEncoder().encode(newValue) }
    }
}

/// A hand-made detail the user placed on a note: a strip of washi tape, a sticker, an ink mark.
public struct Decoration: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case washi, sticker, ink }
    public var id: UUID = UUID()
    public var kind: Kind
    /// Pattern for washi ("stripes", "dots", "grid", "gingham", "zigzag", "solid"), symbol/emoji for stickers, shape for ink.
    public var style: String
    public var colorName: String
    /// Position relative to the note card, 0...1 in both axes.
    public var x: Double
    public var y: Double
    public var rotation: Double

    public init(kind: Kind, style: String, colorName: String, x: Double, y: Double, rotation: Double = 0) {
        self.kind = kind
        self.style = style
        self.colorName = colorName
        self.x = x
        self.y = y
        self.rotation = rotation
    }
}

public enum DottSchema {
    public static let models: [any PersistentModel.Type] = [Area.self, Todo.self, Note.self]
}
