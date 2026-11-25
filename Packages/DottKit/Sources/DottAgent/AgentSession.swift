import DottMCP
import Foundation

/// One connection's MCP session: JSON-RPC 2.0 in, JSON-RPC 2.0 out.
///
/// The app is the MCP server (`dott mcp` only relays), so this is the single
/// place that knows the protocol and, through `AgentTools`, the tool list.
/// Implements `initialize`, `ping`, `tools/list` and `tools/call`, and the
/// `notifications/cancelled` notification; other notifications
/// (`notifications/initialized`) need nothing from us. We never send
/// requests, so replies from the peer are ignored.
///
/// Lines arrive in order (`receive`, from the connection's stream). Tool
/// calls run one at a time, in the order they came, from a bounded queue:
/// an agent's changes never interleave, and a peer can't pile up unbounded
/// work. The other requests are answered at once. A cancelled call is
/// dropped from the queue, or, if it's running, its task is cancelled and,
/// as MCP asks, it gets no reply. Every call's arguments are checked
/// against its tool's schema before it runs (`AgentArguments`).
@MainActor
final class AgentSession {
    /// Tool calls waiting behind the running one; more is a broken peer.
    static let maxQueuedCalls = 32

    static let instructions = """
    Dott is the user's own notes, todos and calendar app, and these tools read and change \
    their real data. Start with get_agenda for "what's on today" or "plan my week": it gives \
    the day's calendar events and todos, plus overdue todos. Items carry stable ids \
    ([id: …]); pass them to update_* and delete_*. Dates are YYYY-MM-DD, "today" or \
    "tomorrow"; times are "HH:mm" (24-hour, local) or ISO 8601. Replies give dates as \
    ISO 8601 with the user's UTC offset, and the weekday. To finish a todo, update_todo with \
    done: true; to add to a note, update_note with append. Only change, move or delete \
    things the user asked you to, especially calendar events, which other people may see; \
    then tell the user what you changed. Deleting works only when the user has turned on \
    Settings ▸ Agents ▸ Let agents delete things in Dott.
    """

    let id: UUID
    /// The client's display name ("Claude Code"), from `initialize`; the
    /// peer process's name until then.
    private(set) var clientName: String

    private weak var host: AgentHost?
    private let send: (Data) -> Void
    private var queue: [Call] = []
    private var running: (key: RequestKey, task: Task<Void, Never>)?
    private var drain: Task<Void, Never>?
    private var closed = false

    /// - Parameter send: writes one message (a line, without the newline).
    init(id: UUID, clientName: String, host: AgentHost, send: @escaping (Data) -> Void) {
        self.id = id
        self.clientName = clientName
        self.host = host
        self.send = send
    }

    /// “claude-code” → “Claude Code”: how Settings, the activity log and a
    /// todo's agent mark name a client.
    nonisolated static func displayName(_ client: String) -> String {
        switch client {
        case "claude-code": "Claude Code"
        case "codex-mcp-client", "codex": "Codex"
        case "dott", "dott-cli": "dott CLI"
        default: client
        }
    }

    struct RPCError: Error {
        let code: Int
        let message: String
        static func invalidParams(_ m: String) -> RPCError { RPCError(code: -32602, message: m) }
    }

    /// JSON-RPC ids are strings or numbers; this keys them for cancellation.
    private enum RequestKey: Hashable {
        case string(String)
        case number(String)

        init?(_ id: Any) {
            if let s = id as? String {
                self = .string(s)
            } else if let n = id as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
                self = .number(n.stringValue)
            } else {
                return nil
            }
        }
    }

    private struct Call {
        let id: Any
        let key: RequestKey
        let params: [String: Any]
    }

    // MARK: - Receiving

    /// One line from the peer, in the order they arrived.
    func receive(_ line: Data) {
        guard !closed else { return }
        guard let json = try? JSONSerialization.jsonObject(with: line, options: [.fragmentsAllowed]) else {
            return reply(id: NSNull(), error: RPCError(code: -32700, message: "Parse error"))
        }
        guard let msg = json as? [String: Any] else {
            // Batches were dropped from MCP in 2025-06-18.
            return reply(id: NSNull(), error: RPCError(code: -32600, message: "Invalid request: send one JSON-RPC object per line"))
        }
        guard let method = msg["method"] as? String else { return } // a reply; we never send requests
        let params = msg["params"] as? [String: Any] ?? [:]

        guard let id = msg["id"], !(id is NSNull) else { return notification(method, params) }
        guard let key = RequestKey(id) else {
            return reply(id: NSNull(), error: RPCError(code: -32600, message: "Invalid request: id must be a string or a number"))
        }
        guard method == "tools/call" else {
            do { reply(id: id, result: try answer(method, params)) } catch {
                reply(id: id, error: error as? RPCError ?? RPCError(code: -32603, message: error.localizedDescription))
            }
            return
        }
        guard queue.count < Self.maxQueuedCalls else {
            return reply(id: id, error: RPCError(code: -32000, message: "Too many tool calls in flight; wait for replies before sending more."))
        }
        queue.append(Call(id: id, key: key, params: params))
        if drain == nil {
            drain = Task { await runQueue() }
        }
    }

    private func notification(_ method: String, _ params: [String: Any]) {
        guard method == "notifications/cancelled", let raw = params["requestId"], let key = RequestKey(raw) else { return }
        queue.removeAll { $0.key == key }
        if let running, running.key == key { running.task.cancel() }
    }

    /// Waits until every queued call has been answered (tests).
    func idle() async {
        await drain?.value
    }

    /// Stops at once, before any line still in flight is handled
    /// (Disconnect): later lines are ignored, queued calls dropped, and the
    /// running one cancelled. Nothing more is sent.
    func halt() {
        closed = true
        queue.removeAll()
        running?.task.cancel()
    }

    /// The connection closed: queued calls are dropped and the running one
    /// cancelled.
    func close() async {
        halt()
        await drain?.value
    }

    // MARK: - Requests

    private func answer(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        switch method {
        case "initialize":
            if let info = params["clientInfo"] as? [String: Any], let name = info["name"] as? String, !name.isEmpty {
                clientName = Self.displayName(name)
                host?.identify(id, name: clientName)
            }
            return [
                "protocolVersion": DottMCP.negotiate(params["protocolVersion"] as? String),
                "capabilities": ["tools": ["listChanged": true]],
                "serverInfo": ["name": DottMCP.serverName, "title": DottMCP.serverTitle, "version": DottMCP.version],
                "instructions": Self.instructions,
            ]
        case "ping":
            return [:]
        case "tools/list":
            return ["tools": AgentTools.all.map(\.definition)]
        default:
            throw RPCError(code: -32601, message: "Method not found: \(method)")
        }
    }

    private func runQueue() async {
        while !queue.isEmpty {
            let next = queue.removeFirst()
            let task = Task { await self.run(next) }
            running = (next.key, task)
            await task.value
            running = nil
        }
        drain = nil
    }

    private func run(_ c: Call) async {
        let result: [String: Any]
        do {
            guard let name = c.params["name"] as? String else { throw RPCError.invalidParams("tools/call needs a tool name") }
            guard let tool = AgentTools.named(name) else { throw RPCError.invalidParams("Unknown tool: \(name)") }
            let raw = c.params["arguments"] ?? NSNull()
            guard raw is NSNull || raw is [String: Any] else { throw RPCError.invalidParams("tools/call arguments must be an object") }
            // MCP: a cancelled request gets no response, and does nothing.
            guard !Task.isCancelled else { return }
            guard let host else { throw RPCError(code: -32603, message: "Dott isn't available.") }
            result = AgentTools.execute(tool, arguments: raw as? [String: Any] ?? [:], client: clientName, host: host).json
        } catch {
            return reply(id: c.id, error: error as? RPCError ?? RPCError(code: -32603, message: error.localizedDescription))
        }
        guard !Task.isCancelled else { return }
        reply(id: c.id, result: result)
    }

    // MARK: - Replies

    private func reply(id: Any, result: [String: Any]) {
        write(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func reply(id: Any, error: RPCError) {
        write(["jsonrpc": "2.0", "id": id, "error": ["code": error.code, "message": error.message]])
    }

    private func write(_ object: [String: Any]) {
        guard !closed else { return }
        // JSONSerialization escapes newlines inside strings, so one message
        // is always one line.
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return }
        send(data)
    }
}
