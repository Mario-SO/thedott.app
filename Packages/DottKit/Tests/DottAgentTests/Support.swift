import DottModel
import Foundation
import SwiftData
@testable import DottAgent

/// Noon on the sample week's Wednesday, 2026-11-25: "now" for every test.
let testNow = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: SampleData.referenceDay)!

/// An in-memory store with the sample data, sample calendar events, and a
/// log, standing in for `AgentService`.
@MainActor
final class TestHost: AgentHost {
    let container: ModelContainer
    let calendar: CalendarService
    var allowsDelete = false
    var identified: [String] = []
    var logs: [(client: String, tool: String, detail: String, ok: Bool)] = []

    init(seed: Bool = true, calendar: CalendarService = CalendarService(samples: SampleData.events)) throws {
        container = try DottStore.makeContainer(.inMemory)
        self.calendar = calendar
        if seed {
            SampleData.seed(container.mainContext)
            try container.mainContext.save()
        }
    }

    var context: ModelContext { container.mainContext }

    func world() -> AgentWorld? {
        AgentWorld(context: container.mainContext, calendar: calendar, allowsDelete: allowsDelete, dates: AgentDates(now: testNow))
    }

    func identify(_ session: UUID, name: String) { identified.append(name) }

    func log(client: String, tool: String, detail: String, ok: Bool) {
        logs.append((client, tool, detail, ok))
    }

    /// Runs a tool as Claude Code would.
    @discardableResult
    func call(_ name: String, _ args: [String: Any] = [:]) -> (text: String, isError: Bool) {
        guard let tool = AgentTools.named(name) else { return ("no tool \(name)", true) }
        let execution = AgentTools.execute(tool, arguments: args, client: "Claude Code", host: self)
        return (execution.text, execution.isError)
    }

    func todos() throws -> [Todo] { try context.fetch(FetchDescriptor<Todo>()) }
    func notes() throws -> [Note] { try context.fetch(FetchDescriptor<Note>()) }

    func todo(titled title: String) throws -> Todo? { try todos().first { $0.title == title } }
    func note(titled title: String) throws -> Note? { try notes().first { $0.title == title } }
}

/// The UUID in “[id: …]” in a tool's reply.
func firstID(in text: String) -> String? {
    guard let r = text.range(of: "[id: ") else { return nil }
    let rest = text[r.upperBound...]
    guard let end = rest.firstIndex(of: "]") else { return nil }
    return String(rest[..<end])
}
