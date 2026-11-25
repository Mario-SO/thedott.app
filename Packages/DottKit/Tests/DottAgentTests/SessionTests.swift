import DottMCP
import Foundation
import Testing
@testable import DottAgent

/// The JSON-RPC side of a session, without a socket.
@MainActor
struct SessionTests {
    final class Outbox {
        var messages: [[String: Any]] = []
        func add(_ data: Data) {
            if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { messages.append(object) }
        }
    }

    private func session(_ host: TestHost) -> (AgentSession, Outbox) {
        let outbox = Outbox()
        let session = AgentSession(id: UUID(), clientName: "dott", host: host) { outbox.add($0) }
        return (session, outbox)
    }

    private func line(_ json: String) -> Data { Data(json.utf8) }

    @Test func initializeAnswersWithServerInfoAndIdentifiesTheClient() throws {
        let host = try TestHost()
        let (s, out) = session(host)
        s.receive(line(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"claude-code","version":"2.0"}}}"#))
        let reply = try #require(out.messages.first)
        #expect(reply["jsonrpc"] as? String == "2.0")
        #expect(reply["id"] as? Int == 1)
        let result = try #require(reply["result"] as? [String: Any])
        #expect(result["protocolVersion"] as? String == "2024-11-05")
        let info = try #require(result["serverInfo"] as? [String: Any])
        #expect(info["name"] as? String == "dott")
        #expect(info["title"] as? String == "Dott")
        #expect(info["version"] as? String == DottMCP.version)
        let tools = try #require((result["capabilities"] as? [String: Any])?["tools"] as? [String: Any])
        #expect(tools["listChanged"] as? Bool == true)
        #expect((result["instructions"] as? String)?.contains("get_agenda") == true)
        #expect(s.clientName == "Claude Code")
        #expect(host.identified == ["Claude Code"])

        // An unknown version gets ours.
        s.receive(line(#"{"jsonrpc":"2.0","id":"b","method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#))
        let second = try #require(out.messages.last?["result"] as? [String: Any])
        #expect(second["protocolVersion"] as? String == DottMCP.protocolVersions[0])
    }

    @Test func listsToolsVerbatim() throws {
        let (s, out) = session(try TestHost())
        s.receive(line(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#))
        let tools = try #require((out.messages.first?["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        #expect(tools.count == AgentToolSchema.tools.count)
        #expect(tools.first?["name"] as? String == "get_agenda")
        #expect(tools.allSatisfy { ($0["inputSchema"] as? [String: Any])?["additionalProperties"] as? Bool == false })
    }

    @Test func pingAndUnknownMethods() throws {
        let (s, out) = session(try TestHost())
        s.receive(line(#"{"jsonrpc":"2.0","id":3,"method":"ping"}"#))
        #expect((out.messages.last?["result"] as? [String: Any])?.isEmpty == true)
        s.receive(line(#"{"jsonrpc":"2.0","id":4,"method":"resources/list"}"#))
        #expect((out.messages.last?["error"] as? [String: Any])?["code"] as? Int == -32601)
        // Notifications and replies get no answer.
        s.receive(line(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))
        s.receive(line(#"{"jsonrpc":"2.0","id":9,"result":{}}"#))
        #expect(out.messages.count == 2)
    }

    @Test func rejectsBatchesBadJSONAndBadIDs() throws {
        let (s, out) = session(try TestHost())
        s.receive(line(#"[{"jsonrpc":"2.0","id":1,"method":"ping"}]"#))
        #expect((out.messages[0]["error"] as? [String: Any])?["code"] as? Int == -32600)
        #expect(out.messages[0]["id"] is NSNull)
        s.receive(line("{not json"))
        #expect((out.messages[1]["error"] as? [String: Any])?["code"] as? Int == -32700)
        s.receive(line(#"{"jsonrpc":"2.0","id":true,"method":"ping"}"#))
        #expect((out.messages[2]["error"] as? [String: Any])?["code"] as? Int == -32600)
    }

    @Test func callsToolsInOrder() async throws {
        let host = try TestHost()
        let (s, out) = session(host)
        s.receive(line(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"codex-mcp-client"}}}"#))
        s.receive(line(#"{"jsonrpc":"2.0","id":10,"method":"tools/call","params":{"name":"create_todo","arguments":{"title":"Water the plants","day":"today"}}}"#))
        s.receive(line(#"{"jsonrpc":"2.0","id":11,"method":"tools/call","params":{"name":"list_todos","arguments":{"query":"plants"}}}"#))
        s.receive(line(#"{"jsonrpc":"2.0","id":12,"method":"tools/call","params":{"name":"create_todo","arguments":{"nope":1}}}"#))
        s.receive(line(#"{"jsonrpc":"2.0","id":13,"method":"tools/call","params":{"name":"fly"}}"#))
        await s.idle()
        let replies = out.messages.dropFirst().map { $0 }
        #expect(replies.map { $0["id"] as? Int } == [10, 11, 12, 13])
        let created = try #require(replies[0]["result"] as? [String: Any])
        #expect(created["isError"] == nil)
        let text = try #require((created["content"] as? [[String: Any]])?.first?["text"] as? String)
        #expect(text.contains("Created todo"))
        #expect(created["structuredContent"] == nil)
        let listed = try #require(((replies[1]["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String)
        #expect(listed.contains("Water the plants"))
        #expect((replies[2]["result"] as? [String: Any])?["isError"] as? Bool == true)
        #expect((replies[3]["error"] as? [String: Any])?["code"] as? Int == -32602)
        #expect(try host.todo(titled: "Water the plants")?.lastAgent == "Codex")
    }

    @Test func cancelledCallsGetNoReplyAndDoNothing() async throws {
        let host = try TestHost()
        let (s, out) = session(host)
        s.receive(line(#"{"jsonrpc":"2.0","id":"x","method":"tools/call","params":{"name":"create_todo","arguments":{"title":"Never"}}}"#))
        s.receive(line(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":"x"}}"#))
        await s.idle()
        #expect(out.messages.isEmpty)
        #expect(try host.todo(titled: "Never") == nil)
    }

    @Test func boundsTheQueue() async throws {
        let host = try TestHost()
        let (s, out) = session(host)
        for i in 0..<(AgentSession.maxQueuedCalls + 3) {
            s.receive(line(#"{"jsonrpc":"2.0","id":\#(i),"method":"tools/call","params":{"name":"list_lists"}}"#))
        }
        let refused = out.messages.filter { ($0["error"] as? [String: Any])?["code"] as? Int == -32000 }
        #expect(refused.count == 3)
        await s.idle()
        #expect(out.messages.count == AgentSession.maxQueuedCalls + 3)
    }

    @Test func haltStopsEverything() async throws {
        let (s, out) = session(try TestHost())
        s.receive(line(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_lists"}}"#))
        s.halt()
        s.receive(line(#"{"jsonrpc":"2.0","id":2,"method":"ping"}"#))
        await s.idle()
        #expect(out.messages.isEmpty)
    }

    @Test func displayNames() {
        #expect(AgentSession.displayName("claude-code") == "Claude Code")
        #expect(AgentSession.displayName("codex-mcp-client") == "Codex")
        #expect(AgentSession.displayName("cursor") == "cursor")
    }
}
