import DottModel
import Foundation
import SwiftData

/// A tool failure the agent should see and can recover from.
struct AgentToolError: Error {
    let message: String
    /// What the activity log says instead of `message`, when the message
    /// quotes the user's content (a title, a list name).
    let log: String?
    init(_ message: String, log: String? = nil) { self.message = message; self.log = log }

    static let deleteOff = AgentToolError(
        "Deleting is turned off in Dott. Ask the user to delete it themselves, or to turn on Settings ▸ Agents ▸ Let agents delete things. To finish a todo, use update_todo with done: true instead."
    )

    static let calendarOff = AgentToolError(
        "Dott can't see the user's calendar: Calendar access isn't allowed. Ask the user to open Dott and allow Calendar access (Dott ▸ Settings ▸ General ▸ Allow Calendar Access, or System Settings ▸ Privacy & Security ▸ Calendars)."
    )

    static let notReady = AgentToolError("Dott is still starting up. Try again in a moment.")
}

struct AgentToolResult {
    /// MCP content: text only. No structuredContent: Claude Code shows a
    /// tool's structured content instead of its text when it has one.
    var text: String
    /// One line for the activity log. Never the user's content: counts,
    /// lengths and ids only ("created todo (23 chars)").
    var log: String

    init(_ text: String, log: String) {
        self.text = text
        self.log = log
    }

    var json: [String: Any] { ["content": [["type": "text", "text": text]]] }
}

/// What tools act on: the app's store and calendar, and the user's consent
/// for deleting. Built per call, on the main actor.
@MainActor
struct AgentWorld {
    let context: ModelContext
    let calendar: CalendarService
    /// Settings ▸ Agents ▸ Let agents delete things.
    let allowsDelete: Bool
    var dates = AgentDates()
}

/// Who tools and sessions report to: the agent service in the app, a
/// stand-in in tests.
@MainActor
protocol AgentHost: AnyObject {
    /// Nil until the app has handed over its store.
    func world() -> AgentWorld?
    /// `initialize` told us who the client is.
    func identify(_ session: UUID, name: String)
    func log(client: String, tool: String, detail: String, ok: Bool)
}

/// A tool: its definition from tools.json and its implementation.
struct AgentTool {
    let schema: AgentToolSchema.Tool
    let run: @MainActor (AgentToolContext) throws -> AgentToolResult

    var name: String { schema.name }
    /// The `tools/list` entry.
    var definition: [String: Any] { schema.definition }
}

/// One call's checked arguments, the world it acts on and the client
/// making it.
///
/// Arguments are checked against the tool's schema before the call
/// (`AgentArguments.validate`), so these accessors only convert. In debug
/// builds, reading a key the schema doesn't declare is an assertion
/// failure: an implementation can't quietly grow an undocumented argument.
@MainActor
final class AgentToolContext {
    private let args: [String: Any]
    private let declared: Set<String>?
    let world: AgentWorld
    /// The client's display name ("Claude Code"): what `lastAgent` records.
    let client: String

    init(args: [String: Any], world: AgentWorld, client: String, tool: AgentTool? = nil) {
        self.args = args
        self.world = world
        self.client = client
        declared = tool.map { Set($0.schema.properties.keys) }
    }

    var context: ModelContext { world.context }
    var dates: AgentDates { world.dates }

    private func value(_ key: String) -> Any? {
        assert(declared?.contains(key) ?? true, "argument “\(key)” isn't in the tool's input schema (tools.json)")
        return args[key]
    }

    func has(_ key: String) -> Bool { value(key) != nil }

    /// A string argument as sent, empty included.
    func text(_ key: String) -> String? { value(key) as? String }

    /// A string argument, trimmed; nil when missing or blank.
    func string(_ key: String) -> String? {
        guard let t = text(key)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    func require(_ key: String) throws -> String {
        guard let s = string(key) else { throw AgentToolError("Missing required argument “\(key)”.") }
        return s
    }

    func bool(_ key: String) -> Bool? { value(key) as? Bool }

    func int(_ key: String) throws -> Int? {
        guard let raw = value(key) else { return nil }
        guard let number = raw as? NSNumber, let value = Int(exactly: number.doubleValue) else {
            throw AgentToolError("“\(key)” must be an integer in range.")
        }
        return value
    }
}

/// The tools the app serves: tools.json's definitions, each bound by name
/// to its implementation (AgentTools+*.swift).
@MainActor
enum AgentTools {
    static func named(_ name: String) -> AgentTool? { all.first { $0.name == name } }

    /// Each tool's implementation, by the name its definition has.
    static let implementations: [String: @MainActor (AgentToolContext) throws -> AgentToolResult] = [
        "get_agenda": getAgenda,
        "list_todos": listTodos,
        "create_todo": createTodo,
        "update_todo": updateTodo,
        "delete_todo": deleteTodo,
        "list_notes": listNotes,
        "read_note": readNote,
        "create_note": createNote,
        "update_note": updateNote,
        "delete_note": deleteNote,
        "list_lists": listLists,
        "create_list": createList,
        "list_calendars": listCalendars,
        "list_events": listEvents,
        "create_event": createEvent,
        "update_event": updateEvent,
        "delete_event": deleteEvent,
    ]

    /// Every tool tools.json defines that has an implementation, in its
    /// order. A test checks none is missing either way.
    static let all: [AgentTool] = AgentToolSchema.tools.compactMap { schema in
        implementations[schema.name].map { AgentTool(schema: schema, run: $0) }
    }

    struct Execution {
        let text: String
        let isError: Bool

        var json: [String: Any] {
            var reply: [String: Any] = ["content": [["type": "text", "text": text]]]
            if isError { reply["isError"] = true }
            return reply
        }
    }

    /// Checks the arguments, runs the tool and logs it. Tool failures (bad
    /// arguments, no such todo, no calendar access) are results with
    /// `isError`, per MCP, so the agent can read and recover.
    static func execute(_ tool: AgentTool, arguments: [String: Any], client: String, host: AgentHost) -> Execution {
        do {
            let checked = try AgentArguments.validate(arguments, for: tool.schema)
            guard let world = host.world() else { throw AgentToolError.notReady }
            let ctx = AgentToolContext(args: checked, world: world, client: client, tool: tool)
            let result = try tool.run(ctx)
            host.log(client: client, tool: tool.name, detail: result.log, ok: true)
            return Execution(text: result.text, isError: false)
        } catch {
            let text = message(for: error)
            // Only our own errors are known not to quote the user's content.
            let detail = (error as? AgentToolError).map { $0.log ?? $0.message } ?? "failed"
            host.log(client: client, tool: tool.name, detail: detail, ok: false)
            return Execution(text: text, isError: true)
        }
    }

    nonisolated static func message(for error: Error) -> String {
        if error is CancellationError { return "cancelled" }
        if let error = error as? AgentToolError { return error.message }
        return (error as NSError).localizedDescription
    }

    // MARK: - Shared helpers

    /// A UUID argument naming a todo, note or list.
    static func uuid(_ ctx: AgentToolContext, _ key: String = "id", kind: String, hint: String) throws -> UUID {
        let raw = try ctx.require(key)
        guard let id = UUID(uuidString: raw) else {
            throw AgentToolError("No \(kind) with id “\(raw)”. Ids are UUIDs; get them from \(hint).", log: "no such \(kind)")
        }
        return id
    }

    /// A list by name, case-insensitively; a clear error naming the lists there are.
    static func area(named name: String, _ ctx: AgentToolContext) throws -> Area {
        if let area = try DottStore.area(named: name, in: ctx.context) { return area }
        let names = try DottStore.areas(ctx.context).map(\.name)
        let known = names.isEmpty ? "There are no lists yet." : "Lists: \(names.joined(separator: ", "))."
        throw AgentToolError("No list named “\(name)”. \(known) Create one with create_list.", log: "no such list")
    }

    /// Saves the store, so the change is on disk (and syncs) now.
    static func save(_ ctx: AgentToolContext) throws {
        try ctx.context.save()
    }

    static func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String {
        "\(n) \(n == 1 ? one : (many ?? one + "s"))"
    }

    /// One line of a longer text, shortened.
    static func preview(_ text: String, max: Int = 80) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        return line.count > max ? String(line.prefix(max - 1)) + "…" : line
    }
}
