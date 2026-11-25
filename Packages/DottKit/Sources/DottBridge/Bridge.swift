import Darwin
import DottMCP

/// `dott mcp`: the MCP stdio server that agent clients spawn.
///
/// The app is the MCP server: it implements `initialize`, `tools/list` and
/// `tools/call` over its agent socket. This bridge relays stdin → socket and
/// socket → stdout one line at a time, and only speaks for itself while the
/// app can't be reached:
///
/// - App not running, or agents turned off: it answers `initialize` with an
///   empty tool list and a note on how to turn agents on, and keeps retrying
///   the socket. Once it connects it replays the client's `initialize` to the
///   app and sends `notifications/tools/list_changed`, so the tools appear
///   without restarting the agent.
/// - App quits mid-session: requests still in flight get an error reply
///   instead of hanging, and the bridge goes back to retrying.
/// - The user disconnects this agent in the app: the app sends
///   `DottMCP.revokedMethod` and closes. The bridge stops reconnecting for
///   good, answers in-flight and later calls with why, and tells the client
///   its tools changed (to none). The app refuses this process anyway; this
///   makes it stick across an app restart and lets the agent say why.
///
/// Single-threaded: `run` polls stdin and the socket. The other methods are
/// the loop's steps, which tests drive one at a time.
public final class Bridge {
    static let replayID = "\"dott-bridge-init\""
    static let closedNote = "Dott closed the agent connection (it quit, or agents were turned off)."
    static let initializedLine = #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#
    static let listChangedLine = #"{"jsonrpc":"2.0","method":"notifications/tools/list_changed"}"#

    let path: String
    let stdin: LineReader
    let stdout: Int32
    /// How long to wait between connection attempts while offline.
    let retryMilliseconds: Int32

    var app: LineReader?
    /// The client's `initialize` params (JSON), replayed on reconnect.
    var initParams: String?
    var clientInitialized = false
    /// The client got our empty offline tool list; tell it when that changes.
    var servedOffline = false
    var replaying = false
    /// Ids (as `idKey` text) of requests forwarded to the app and not yet
    /// answered, oldest first.
    var inFlight: [String] = []
    /// The user disconnected this agent: never connect again.
    var revoked = false

    /// `input` and `output` are where the MCP client is: stdin and stdout,
    /// or a socketpair in tests.
    public init(
        socketPath: String,
        input: Int32 = STDIN_FILENO,
        output: Int32 = STDOUT_FILENO,
        retryMilliseconds: Int32 = 1500
    ) {
        path = socketPath
        stdin = LineReader(fd: input)
        stdout = output
        self.retryMilliseconds = retryMilliseconds
    }

    var connected: Bool { app != nil }

    /// Relays until the client closes its end: 0 then, 1 if stdin or poll
    /// failed.
    public func run() -> Int32 {
        ignoreSIGPIPE()
        defer { dropApp() }  // answers anything still in flight
        tryConnect()

        while true {
            var fds = [pollfd(fd: stdin.fd, events: Int16(POLLIN), revents: 0)]
            let polled = app
            if let polled { fds.append(pollfd(fd: polled.fd, events: Int16(POLLIN), revents: 0)) }
            // Offline after an initialize: keep looking for the app, unless
            // the user disconnected us.
            let timeout: Int32 = app == nil && initParams != nil && !revoked ? retryMilliseconds : -1
            let rc = poll(&fds, nfds_t(fds.count), timeout)
            if rc < 0 {
                if errno == EINTR { continue }
                warn("dott mcp: poll failed (errno \(errno))")
                return 1
            }
            if rc == 0 {
                tryConnect()
                continue
            }

            let ready = Int16(POLLIN | POLLHUP | POLLERR | POLLNVAL)
            if fds[0].revents & ready != 0 {
                do {
                    if try !stdin.fill() { return 0 }  // the client went away
                } catch {
                    warn("dott mcp: reading stdin failed: \(error)")
                    return 1
                }
                while let line = stdin.next() { fromClient(line) }
            }
            // The app may have been dropped (and replaced) while handling stdin.
            if fds.count == 2, fds[1].revents & ready != 0, let polled, app === polled {
                drainApp()
            }
        }
    }

    func tryConnect() {
        guard app == nil, !revoked, let fd = connectUnix(path) else { return }
        app = LineReader(fd: fd)
        // A reconnect: bring the app up to where the client thinks it is.
        if let params = initParams {
            let replay = #"{"jsonrpc":"2.0","id":\#(Self.replayID),"method":"initialize","params":\#(params)}"#
            do {
                try writeLine(fd, replay)
                replaying = true
                if clientInitialized { try writeLine(fd, Self.initializedLine) }
            } catch {
                dropApp()
            }
        }
    }

    func dropApp() {
        if let app { close(app.fd) }
        app = nil
        replaying = false
        // Nothing will answer these now.
        let why = revoked ? DottMCP.revokedNote : Self.closedNote
        let pending = inFlight
        inFlight.removeAll()
        for id in pending { replyError(id, code: -32000, message: why) }
    }

    func toClient(_ line: [UInt8]) {
        // stdout gone means the client is gone; `run` ends on stdin's EOF.
        try? writeLine(stdout, line)
    }

    func toClient(_ line: String) {
        toClient(Array(line.utf8))
    }

    /// `id` is the client's id as `idKey` writes it, spliced in verbatim.
    func replyError(_ id: String, code: Int, message: String) {
        toClient(#"{"jsonrpc":"2.0","id":\#(id),"error":{"code":\#(code),"message":\#(jsonQuoted(message))}}"#)
    }

    func replyResult(_ id: String, _ result: String) {
        toClient(#"{"jsonrpc":"2.0","id":\#(id),"result":\#(result)}"#)
    }

    var offlineNote: String { revoked ? DottMCP.revokedNote : DottMCP.offlineNote }

    /// A message from the agent client.
    func fromClient(_ line: [UInt8]) {
        if line.allSatisfy({ $0 == 0x20 || $0 == 0x09 }) { return }
        let msg: JSONObject
        do {
            guard let object = try JSONValue.parse(line).object else {
                if connected { return forward(line, id: nil, method: nil, msg: nil) }
                return replyError("null", code: -32600, message: "Invalid request")
            }
            msg = object
        } catch {
            if connected { return forward(line, id: nil, method: nil, msg: nil) }
            return replyError("null", code: -32700, message: "Parse error")
        }
        let method = msg["method"]?.string
        let id = msg["id"].map(idKey)

        switch method {
        case "initialize":
            initParams = (msg["params"] ?? .null).json
        case "notifications/cancelled":
            if let requestID = msg["params"]?["requestId"] {
                let key = idKey(requestID)
                inFlight.removeAll { $0 == key }
            }
        case "notifications/initialized":
            clientInitialized = true
        default:
            break
        }

        if !connected {
            // The client's initialize is the moment to look again; a later
            // message after a reconnect is preceded by the replay.
            if method == "initialize" {
                let saved = initParams
                initParams = nil  // a fresh initialize needs no replay
                tryConnect()
                initParams = saved
            } else {
                tryConnect()  // replays initialize; its reply announces the tools
            }
        }
        if connected { return forward(line, id: id, method: method, msg: msg) }
        offline(method: method, id: id, msg: msg)
    }

    func forward(_ line: [UInt8], id: String?, method: String?, msg: JSONObject?) {
        guard let app else { return }
        // Only requests get answers; a reply the client sends the app doesn't.
        if let id, method != nil, !inFlight.contains(id) { inFlight.append(id) }
        do {
            try writeLine(app.fd, line)
        } catch {
            if let id { inFlight.removeAll { $0 == id } }
            dropApp()
            // Answer it ourselves rather than lose it.
            offline(method: method, id: id, msg: msg)
        }
    }

    func offline(method: String?, id: String?, msg: JSONObject?) {
        guard let method else { return }  // a reply to something we never sent
        guard let id else { return }  // notifications need no answer
        switch method {
        case "initialize":
            let result = JSONValue.object(JSONObject([
                "protocolVersion": .string(DottMCP.negotiate(msg?["params"]?["protocolVersion"]?.string)),
                "capabilities": .object(JSONObject(["tools": .object(JSONObject(["listChanged": .bool(true)]))])),
                "serverInfo": .object(JSONObject([
                    "name": .string(DottMCP.serverName),
                    "title": .string(DottMCP.serverTitle),
                    "version": .string(DottMCP.version),
                ])),
                "instructions": .string(offlineNote),
            ]))
            replyResult(id, result.json)
        case "ping":
            replyResult(id, "{}")
        case "tools/list":
            servedOffline = true
            replyResult(id, #"{"tools":[]}"#)
        case "tools/call":
            let result = JSONValue.object(JSONObject([
                "content": .array([.object(JSONObject(["type": .string("text"), "text": .string(offlineNote)]))]),
                "isError": .bool(true),
            ]))
            replyResult(id, result.json)
        default:
            replyError(id, code: -32601, message: "Method not found")
        }
    }

    func announceTools() {
        servedOffline = false
        toClient(Self.listChangedLine)
    }

    /// A message from the app. Only its envelope is read: replies can be
    /// megabytes, and they're relayed as they are.
    func fromApp(_ line: [UInt8]) {
        if line.allSatisfy({ $0 == 0x20 || $0 == 0x09 }) { return }
        let env = envelope(line)
        if env.revoked {
            // Ours, not the client's: it hears that the tools went.
            revoked = true
            dropApp()
            if clientInitialized { announceTools() }
            return
        }
        if !env.hasMethod, let id = env.id {
            if replaying && id == Self.replayID {
                replaying = false
                if servedOffline { announceTools() }
                return  // our own replayed initialize
            }
            inFlight.removeAll { $0 == id }
        }
        toClient(line)
    }

    /// One read from the app, and every complete line it made.
    func drainApp() {
        guard let reader = app else { return }
        let more = (try? reader.fill()) ?? false
        if !more { return dropApp() }
        while let current = app, current === reader, let line = current.next() {
            fromApp(line)
        }
    }

    private func warn(_ message: String) {
        try? writeLine(STDERR_FILENO, message)
    }
}
