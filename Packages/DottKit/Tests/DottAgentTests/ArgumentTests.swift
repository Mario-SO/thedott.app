import Foundation
import Testing
@testable import DottAgent

/// The schema checks every call goes through, and the definitions themselves.
struct ArgumentTests {
    private func schema(_ name: String) throws -> AgentToolSchema.Tool {
        try #require(AgentToolSchema.tool(name))
    }

    /// Arguments as JSON would decode them (NSNumber booleans included).
    private func args(_ json: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    @Test func acceptsValidArguments() throws {
        let out = try AgentArguments.validate(args(#"{"title":"Buy milk","priority":2,"list":"Work"}"#), for: schema("create_todo"))
        #expect(out["title"] as? String == "Buy milk")
        #expect((out["priority"] as? NSNumber)?.intValue == 2)
    }

    @Test func rejectsUnknownKeys() throws {
        #expect(throws: AgentToolError.self) {
            try AgentArguments.validate(args(#"{"title":"x","colour":"red"}"#), for: schema("create_todo"))
        }
        do {
            _ = try AgentArguments.validate(args(#"{"x":1}"#), for: schema("list_lists"))
            Issue.record("expected an error")
        } catch let e as AgentToolError {
            #expect(e.message.contains("takes none"))
        }
    }

    @Test func checksTypes() throws {
        let todo = try schema("update_todo")
        #expect(throws: AgentToolError.self) { try AgentArguments.validate(args(#"{"id":"a","done":1}"#), for: todo) }
        #expect(throws: AgentToolError.self) { try AgentArguments.validate(args(#"{"id":"a","priority":"high"}"#), for: todo) }
        #expect(throws: AgentToolError.self) { try AgentArguments.validate(args(#"{"id":"a","priority":1.5}"#), for: todo) }
        #expect(throws: AgentToolError.self) { try AgentArguments.validate(args(#"{"id":7}"#), for: todo) }
        #expect(throws: AgentToolError.self) { try AgentArguments.validate(args(#"{"id":"a","priority":true}"#), for: todo) }
        let ok = try AgentArguments.validate(args(#"{"id":"a","done":true}"#), for: todo)
        #expect(ok["done"] as? Bool == true)
    }

    @Test func checksEnums() throws {
        #expect(throws: AgentToolError.self) { try AgentArguments.validate(args(#"{"status":"pending"}"#), for: schema("list_todos")) }
        #expect(throws: AgentToolError.self) { try AgentArguments.validate(args(#"{"name":"x","color":"pink"}"#), for: schema("create_list")) }
        _ = try AgentArguments.validate(args(#"{"status":"done"}"#), for: schema("list_todos"))
    }

    @Test func clampsIntoRange() throws {
        let tool = try schema("list_todos")
        let high = try AgentArguments.validate(args(#"{"limit":100000}"#), for: tool)
        #expect((high["limit"] as? NSNumber)?.intValue == 500)
        let low = try AgentArguments.validate(args(#"{"limit":0}"#), for: tool)
        #expect((low["limit"] as? NSNumber)?.intValue == 1)
        let days = try AgentArguments.validate(args(#"{"days":40}"#), for: schema("get_agenda"))
        #expect((days["days"] as? NSNumber)?.intValue == 14)
    }

    @Test func requiresAndTreatsNullAsMissing() throws {
        #expect(throws: AgentToolError.self) { try AgentArguments.validate([:], for: schema("create_todo")) }
        #expect(throws: AgentToolError.self) { try AgentArguments.validate(args(#"{"title":null}"#), for: schema("create_todo")) }
        let out = try AgentArguments.validate(args(#"{"title":"x","list":null}"#), for: schema("create_todo"))
        #expect(out["list"] == nil)
    }

    @Test func definitionsAreWellFormed() throws {
        let names = AgentToolSchema.tools.map(\.name)
        #expect(Set(names).count == names.count)
        for tool in AgentToolSchema.tools {
            #expect(!tool.title.isEmpty, "\(tool.name) has no title")
            #expect(!tool.description.isEmpty, "\(tool.name) has no description")
            #expect(tool.inputSchema["type"] as? String == "object")
            #expect(tool.inputSchema["additionalProperties"] as? Bool == false, "\(tool.name) is open")
            let annotations = try #require(tool.definition["annotations"] as? [String: Any])
            #expect(annotations["readOnlyHint"] is Bool && annotations["destructiveHint"] is Bool && annotations["openWorldHint"] is Bool)
            for key in tool.required { #expect(tool.properties[key] != nil, "\(tool.name) requires undeclared \(key)") }
            #expect(tool.definition["outputSchema"] == nil, "no structured output: Claude Code would show it instead of the text")
        }
    }

    @MainActor @Test func everyDefinitionHasAnImplementationAndBack() {
        let defined = Set(AgentToolSchema.tools.map(\.name))
        let implemented = Set(AgentTools.implementations.keys)
        #expect(defined == implemented)
        #expect(AgentTools.all.count == AgentToolSchema.tools.count)
        let expected: Set = ["get_agenda", "list_todos", "create_todo", "update_todo", "delete_todo",
                             "list_notes", "read_note", "create_note", "update_note", "delete_note",
                             "list_lists", "create_list", "list_calendars", "list_events",
                             "create_event", "update_event", "delete_event"]
        #expect(defined == expected)
    }
}
