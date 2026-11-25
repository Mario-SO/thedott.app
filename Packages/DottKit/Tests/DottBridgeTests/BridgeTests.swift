import Darwin
import DottMCP
import Foundation
import Testing
@testable import DottBridge

/// The bridge's steps, driven one at a time: the client talks to it over a
/// socketpair (its stdin and stdout are one end), the app is a socketpair or
/// a listening socket under /tmp.
struct BridgeTests {
    @Test func offlineInitializeThenTheAppAppears() throws {
        let path = tempSocketPath("up")
        defer { unlink(path) }
        let client = try pair()
        defer { close(client.0); close(client.1) }
        let b = Bridge(socketPath: path, input: client.0, output: client.0)
        defer { b.dropApp() }
        let fromBridge = LineReader(fd: client.1)

        // Offline: the bridge answers initialize and tools/list itself.
        b.tryConnect()
        #expect(!b.connected)
        b.fromClient(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}"#)
        let initialized = try expectLine(fromBridge, #""protocolVersion":"2025-03-26""#)
        #expect(initialized.contains(#""capabilities":{"tools":{"listChanged":true}}"#))
        #expect(initialized.contains(#""serverInfo":{"name":"dott","title":"Dott","version":"\#(DottMCP.version)"}"#))
        #expect(initialized.contains(jsonQuoted(DottMCP.offlineNote)))
        b.fromClient(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        b.fromClient(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        try expectLine(fromBridge, #""id":2,"result":{"tools":[]}"#)
        #expect(b.servedOffline)

        // The app starts: the bridge connects and replays the handshake.
        let server = try listen(path)
        defer { close(server) }
        b.tryConnect()
        #expect(b.connected)
        let appFD = try acceptOne(server)
        defer { close(appFD) }
        let atApp = LineReader(fd: appFD)
        try expectLine(atApp, #""id":"dott-bridge-init","method":"initialize","params":{"protocolVersion":"2025-03-26"}"#)
        try expectLine(atApp, "notifications/initialized")

        // The app's reply to the replay never reaches the client; the client
        // hears that the tools changed instead.
        try send(appFD, #"{"jsonrpc":"2.0","id":"dott-bridge-init","result":{"protocolVersion":"2025-03-26"}}"#)
        b.drainApp()
        #expect(try readText(fromBridge) == #"{"jsonrpc":"2.0","method":"notifications/tools/list_changed"}"#)
        #expect(!b.servedOffline)

        // From now on requests are relayed both ways.
        b.fromClient(#"{"jsonrpc":"2.0","id":3,"method":"tools/list"}"#)
        try expectLine(atApp, #""id":3"#)
        #expect(b.inFlight == ["3"])
        try send(appFD, #"{"jsonrpc":"2.0","id":3,"result":{"tools":[{"name":"get_agenda"}]}}"#)
        b.drainApp()
        try expectLine(fromBridge, "get_agenda")
        #expect(b.inFlight.isEmpty)
        expectQuiet(client.1)
    }

    @Test func theFirstInitializeConnectsWithoutAReplay() throws {
        let path = tempSocketPath("first")
        defer { unlink(path) }
        let server = try listen(path)
        defer { close(server) }
        let client = try pair()
        defer { close(client.0); close(client.1) }
        let b = Bridge(socketPath: path, input: client.0, output: client.0)
        defer { b.dropApp() }
        let fromBridge = LineReader(fd: client.1)

        // Not connected at startup (say the app wasn't up yet); the client's
        // initialize connects, and goes through as itself.
        b.fromClient(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#)
        #expect(b.connected && !b.replaying)
        let appFD = try acceptOne(server)
        defer { close(appFD) }
        let atApp = LineReader(fd: appFD)
        let first = try readText(atApp)
        #expect(first.contains(#""id":1,"method":"initialize""#))
        #expect(!first.contains("dott-bridge-init"))
        try send(appFD, #"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-06-18"}}"#)
        b.drainApp()
        try expectLine(fromBridge, #""id":1,"result""#)
        expectQuiet(client.1)  // no list_changed: the client never saw an empty list
        expectQuiet(appFD)
    }

    @Test func theAppQuitsAndComesBack() throws {
        let path = tempSocketPath("back")
        defer { unlink(path) }
        let server = try listen(path)  // closed below, once
        let client = try pair()
        defer { close(client.0); close(client.1) }
        let b = Bridge(socketPath: path, input: client.0, output: client.0)
        defer { b.dropApp() }
        let fromBridge = LineReader(fd: client.1)

        b.tryConnect()
        let app1 = try acceptOne(server)
        b.fromClient(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#)
        b.fromClient(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        try send(app1, #"{"jsonrpc":"2.0","id":1,"result":{}}"#)
        b.drainApp()
        try expectLine(fromBridge, #""id":1,"result":{}"#)

        // It quits with a call in flight.
        b.fromClient(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"get_agenda"}}"#)
        close(app1)
        b.drainApp()
        #expect(!b.connected)
        try expectLine(fromBridge, #""id":2,"error":{"code":-32000,"message":"Dott closed the agent connection"#)

        // Offline again, so nothing's listening: tools/list is empty.
        close(server)
        b.fromClient(#"{"jsonrpc":"2.0","id":3,"method":"tools/list"}"#)
        try expectLine(fromBridge, #""id":3,"result":{"tools":[]}"#)

        // It comes back: the next message replays the handshake first.
        let server2 = try listen(path)
        defer { close(server2) }
        b.fromClient(#"{"jsonrpc":"2.0","id":4,"method":"ping"}"#)
        #expect(b.connected)
        let app2 = try acceptOne(server2)
        defer { close(app2) }
        let atApp = LineReader(fd: app2)
        try expectLine(atApp, #""id":"dott-bridge-init","method":"initialize","params":{}"#)
        try expectLine(atApp, "notifications/initialized")
        try expectLine(atApp, #""id":4,"method":"ping""#)
        try send(app2, #"{"jsonrpc":"2.0","id":"dott-bridge-init","result":{}}"#)
        try send(app2, #"{"jsonrpc":"2.0","id":4,"result":{}}"#)
        b.drainApp()
        try expectLine(fromBridge, "notifications/tools/list_changed")
        try expectLine(fromBridge, #""id":4,"result":{}"#)
    }

    @Test func offlineAnswers() throws {
        let client = try pair()
        defer { close(client.0); close(client.1) }
        let b = Bridge(socketPath: "/nonexistent/dott.sock", input: client.0, output: client.0)
        let fromBridge = LineReader(fd: client.1)

        // An unknown revision gets ours.
        b.fromClient(#"{"jsonrpc":"2.0","id":"i","method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#)
        try expectLine(fromBridge, #""id":"i","result":{"protocolVersion":"\#(DottMCP.protocolVersions[0])""#)
        // Notifications get no reply.
        b.fromClient(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        b.fromClient("")
        b.fromClient(" \t")
        b.fromClient(#"{"jsonrpc":"2.0","id":5,"method":"ping"}"#)
        #expect(try readText(fromBridge) == #"{"jsonrpc":"2.0","id":5,"result":{}}"#)
        b.fromClient(#"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"create_todo"}}"#)
        let call = try readText(fromBridge)
        #expect(call == #"{"jsonrpc":"2.0","id":6,"result":{"content":[{"type":"text","text":\#(jsonQuoted(DottMCP.offlineNote))}],"isError":true}}"#)
        b.fromClient(#"{"jsonrpc":"2.0","id":7,"method":"resources/list"}"#)
        #expect(try readText(fromBridge) == #"{"jsonrpc":"2.0","id":7,"error":{"code":-32601,"message":"Method not found"}}"#)
        b.fromClient("{not json")
        #expect(try readText(fromBridge) == #"{"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"Parse error"}}"#)
        b.fromClient("[1,2]")
        #expect(try readText(fromBridge) == #"{"jsonrpc":"2.0","id":null,"error":{"code":-32600,"message":"Invalid request"}}"#)
        // A reply to something we never sent: dropped.
        b.fromClient(#"{"jsonrpc":"2.0","id":9,"result":{}}"#)
        expectQuiet(client.1)
        #expect(!b.servedOffline)
    }

    @Test func theAppsDisconnectSticks() throws {
        let path = tempSocketPath("rv")
        defer { unlink(path) }
        let server = try listen(path)
        defer { close(server) }
        let client = try pair()
        defer { close(client.0); close(client.1) }
        let b = Bridge(socketPath: path, input: client.0, output: client.0)
        defer { b.dropApp() }
        let fromBridge = LineReader(fd: client.1)

        b.fromClient(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#)
        b.fromClient(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        #expect(b.connected)
        let appFD = try acceptOne(server)
        defer { close(appFD) }
        try send(appFD, #"{"jsonrpc":"2.0","id":1,"result":{}}"#)
        b.drainApp()
        try expectLine(fromBridge, #""id":1,"result""#)
        b.fromClient(#"{"jsonrpc":"2.0","id":"x","method":"tools/call"}"#)
        #expect(b.inFlight == [#""x""#])

        // The user disconnects it: the app says so, and closes.
        try send(appFD, #"{"jsonrpc":"2.0","method":"notifications/dott/disconnected","params":{"message":"bye"}}"#)
        b.drainApp()
        #expect(b.revoked && !b.connected)
        try expectLine(fromBridge, #""id":"x","error":{"code":-32000,"message":"The user disconnected this agent"#)
        try expectLine(fromBridge, "notifications/tools/list_changed")

        // The app would take it back (it's listening); the bridge doesn't try.
        b.tryConnect()
        b.fromClient(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        #expect(!b.connected)
        try expectLine(fromBridge, #"{"tools":[]}"#)
        b.fromClient(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"get_agenda"}}"#)
        let call = try expectLine(fromBridge, "The user disconnected this agent")
        #expect(call.contains(#""isError":true"#))
        b.fromClient(#"{"jsonrpc":"2.0","id":4,"method":"initialize","params":{}}"#)
        try expectLine(fromBridge, jsonQuoted(DottMCP.revokedNote))
        #expect(!pendingConnection(server))  // no second connection

        // The notice itself is the app's, never relayed to the client; read
        // the same however a JSON writer escapes its slashes.
        for notice in [
            #"{"method":"notifications/dott/disconnected"}"#,
            #"{"method":"notifications\/dott\/disconnected","params":{}}"#,
            #"{"params":{"method":"x"},"method":"notifications/dott/disconnected"}"#,
        ] {
            let env = envelope(Array(notice.utf8))
            #expect(env.revoked && env.hasMethod && env.id == nil)
        }
    }

    @Test func theDisconnectBeforeTheClientInitializedIsQuiet() throws {
        let client = try pair()
        defer { close(client.0); close(client.1) }
        let app = try pair()
        defer { close(app.1) }
        let b = Bridge(socketPath: "/nonexistent/dott.sock", input: client.0, output: client.0)
        b.app = LineReader(fd: app.0)  // closed by dropApp
        try send(app.1, #"{"jsonrpc":"2.0","method":"notifications/dott/disconnected"}"#)
        b.drainApp()
        #expect(b.revoked && !b.connected)
        expectQuiet(client.1)
    }

    @Test func requestsInFlightWhenTheAppQuitsGetAnError() throws {
        let client = try pair()
        defer { close(client.0); close(client.1) }
        let app = try pair()
        defer { close(app.1) }
        let b = Bridge(socketPath: "/nonexistent/dott.sock", input: client.0, output: client.0)
        b.app = LineReader(fd: app.0)  // closed by dropApp
        let fromBridge = LineReader(fd: client.1)

        b.fromClient(#"{"jsonrpc":"2.0","id":"x","method":"tools/call"}"#)
        b.fromClient(#"{"jsonrpc":"2.0","id":7,"method":"tools/list"}"#)
        // A reply the client sends the app is not a request of its own.
        b.fromClient(#"{"jsonrpc":"2.0","id":"app-1","result":{}}"#)
        #expect(b.inFlight == [#""x""#, "7"])
        shutdown(app.1, SHUT_WR)
        b.drainApp()
        #expect(!b.connected)
        try expectLine(fromBridge, #""id":"x","error":{"code":-32000"#)
        try expectLine(fromBridge, #""id":7,"error":{"code":-32000"#)
        expectQuiet(client.1)
    }

    @Test(arguments: [#""cancel-me""#, "42"])
    func cancelledRequestsLeaveNoInFlightIds(id: String) throws {
        let client = try pair()
        defer { close(client.0); close(client.1) }
        let app = try pair()
        defer { close(app.1) }
        let b = Bridge(socketPath: "/nonexistent/dott.sock", input: client.0, output: client.0)
        b.app = LineReader(fd: app.0)
        let atApp = LineReader(fd: app.1)

        b.fromClient(#"{"id":\#(id),"method":"tools/call"}"#)
        #expect(b.inFlight.count == 1)
        b.fromClient(#"{"method":"notifications/cancelled","params":{"requestId":\#(id)}}"#)
        try expectLine(atApp, "tools/call")
        try expectLine(atApp, "notifications/cancelled")
        #expect(b.inFlight.isEmpty)
        b.dropApp()
        // A ping must be the next reply, with no spurious cancellation error.
        b.fromClient(#"{"id":99,"method":"ping"}"#)
        try expectLine(LineReader(fd: client.1), #""id":99,"result":{}"#)
    }

    @Test func repliesMatchRequestsHoweverTheirIdsAreWritten() throws {
        let client = try pair()
        defer { close(client.0); close(client.1) }
        let app = try pair()
        defer { close(app.1) }
        let b = Bridge(socketPath: "/nonexistent/dott.sock", input: client.0, output: client.0)
        defer { b.dropApp() }
        b.app = LineReader(fd: app.0)
        let fromBridge = LineReader(fd: client.1)

        b.fromClient(#"{"id":"a/b","method":"tools/call"}"#)
        b.fromClient(#"{"id":"\u00e9t\u00e9","method":"tools/call"}"#)
        b.fromClient(#"{"id":1.0,"method":"tools/call"}"#)
        #expect(b.inFlight.count == 3)
        // The app's writer escapes differently; the replies still match.
        try send(app.1, #"{"jsonrpc":"2.0","id":"a\/b","result":{}}"#)
        try send(app.1, #"{"jsonrpc":"2.0","id":"été","result":{}}"#)
        try send(app.1, #"{"jsonrpc":"2.0","id":1,"result":{}}"#)
        b.drainApp()
        for _ in 0..<3 { try readText(fromBridge) }
        #expect(b.inFlight.isEmpty)
    }

    @Test func aFailedWriteToTheAppIsAnsweredOffline() throws {
        let client = try pair()
        defer { close(client.0); close(client.1) }
        let app = try pair()
        let b = Bridge(socketPath: "/nonexistent/dott.sock", input: client.0, output: client.0)
        b.app = LineReader(fd: app.0)
        let fromBridge = LineReader(fd: client.1)
        close(app.1)  // the app is gone before the bridge notices

        b.fromClient(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
        #expect(!b.connected && b.inFlight.isEmpty)
        try expectLine(fromBridge, #""id":1,"result":{"tools":[]}"#)
        #expect(b.servedOffline)
    }

    @Test func emptyAndCRLFLinesFromTheApp() throws {
        let client = try pair()
        defer { close(client.0); close(client.1) }
        let app = try pair()
        defer { close(app.1) }
        let b = Bridge(socketPath: "/nonexistent/dott.sock", input: client.0, output: client.0)
        defer { b.dropApp() }
        b.app = LineReader(fd: app.0)
        let fromBridge = LineReader(fd: client.1)
        try writeAll(app.1, Array("\n\r\n{\"id\":1,\"result\":{}}\r\n".utf8))
        b.drainApp()
        #expect(try readText(fromBridge) == #"{"id":1,"result":{}}"#)
        expectQuiet(client.1)
    }

    /// The whole loop, on its own thread: offline at first, the app found
    /// by the poll's retry (a short one here), a multi-megabyte reply
    /// relayed, and a clean exit when the client closes stdin.
    @Test func theRunLoop() throws {
        let path = tempSocketPath("run")
        defer { unlink(path) }
        let client = try pair()
        defer { close(client.1) }
        let bridgeEnd = client.0
        let running = Background { () -> Int32 in
            let code = Bridge(socketPath: path, input: bridgeEnd, output: bridgeEnd, retryMilliseconds: 20).run()
            close(bridgeEnd)
            return code
        }
        let fromBridge = LineReader(fd: client.1)

        try send(client.1, #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#)
        try expectLine(fromBridge, #""id":1,"result":{"protocolVersion":"2025-06-18""#)
        try send(client.1, #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        try send(client.1, #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        try expectLine(fromBridge, #"{"tools":[]}"#)

        // The app starts listening; nobody writes, and the bridge still finds it.
        let server = try listen(path)
        defer { close(server) }
        let appFD = try acceptOne(server)
        defer { close(appFD) }
        let atApp = LineReader(fd: appFD)
        try expectLine(atApp, "dott-bridge-init")
        try expectLine(atApp, "notifications/initialized")
        try send(appFD, #"{"jsonrpc":"2.0","id":"dott-bridge-init","result":{}}"#)
        try expectLine(fromBridge, "notifications/tools/list_changed")

        try send(client.1, #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"get_agenda"}}"#)
        try expectLine(atApp, #""id":3"#)
        let big = String(repeating: "A", count: 3 << 20)
        let reply = #"{"jsonrpc":"2.0","result":{"content":[{"type":"text","text":"{\"id\":9} \#(big)"}]},"id":3}"#
        let writer = Background { () -> Bool in (try? writeLine(appFD, reply)) != nil }
        let relayed = try readText(fromBridge)
        #expect(try writer.wait())
        #expect(relayed == reply)

        // The client goes: the bridge exits 0.
        shutdown(client.1, SHUT_WR)
        #expect(try running.wait() == 0)
    }
}

struct EnvelopeTests {
    @Test func theIdAsInFlightKeysIt() throws {
        let cases: [(String, String?, Bool)] = [
            (#"{"jsonrpc":"2.0","id":3,"result":{"content":[{"data":"AAAA"}]}}"#, "3", false),
            (#"{"result":[1,{"id":9}],"id":"x"}"#, #""x""#, false),
            (#"{"id":"a\"b"}"#, #""a\"b""#, false),
            (#"{"id":"dott-bridge-init","result":{}}"#, Bridge.replayID, false),
            (#"{"method":"notifications/x","id":null}"#, "null", true),
            (#"{"method":"ping"}"#, nil, true),
            ("[1,2]", nil, false),
            ("not json", nil, false),
            (#"{"id":"#, nil, false),
            ("", nil, false),
            ("{}", nil, false),
            // Braces, quotes and an "id" inside strings and nested values.
            (#"{"result":{"text":"}{\"id\":1}","nested":{"id":2,"deeper":[{"id":3},"]"]}},"id":4}"#, "4", false),
            (#"{"result":"\\","id":"\\"}"#, #""\\""#, false),
            (#" { "id" : 5 , "result" : { } } "#, "5", false),
            // An escaped key is still "id"; the last one wins.
            (#"{"\u0069d":6}"#, "6", false),
            (#"{"id":1,"id":2}"#, "2", false),
            (#"{"id":-1.5e3}"#, "-1500", false),
            (#"{"id":true}"#, nil, false),
            (#"{"id":{"a":1}}"#, nil, false),
            (#"{"method":{"x":1}}"#, nil, true),
            // Broken after the id: no envelope at all.
            (#"{"id":1,"result":{"a":}"#, nil, false),
            (#"{"id":1 "result":{}}"#, nil, false),
            (#"{"id":"a\qb"}"#, nil, false),
        ]
        for (line, id, hasMethod) in cases {
            let env = envelope(Array(line.utf8))
            #expect(env.id == id, "\(line)")
            #expect(env.hasMethod == hasMethod, "\(line)")
            #expect(!env.revoked, "\(line)")
        }
        // The same text the client side keys requests by.
        #expect(idKey(try JSONValue.parse(#""a\"b""#)) == #""a\"b""#)
        #expect(idKey(try JSONValue.parse("6")) == "6")
    }

    @Test func deepNestingIsSkippedWithoutRecursion() {
        let depth = 100_000
        let line = #"{"result":"# + String(repeating: "[", count: depth) + String(repeating: "]", count: depth) + #","id":1}"#
        #expect(envelope(Array(line.utf8)).id == "1")
    }
}

struct JSONTests {
    @Test func parseAndWrite() throws {
        let text = #"{"b":1,"a":[true,false,null,"x\n\u0001é😀"],"c":{"d":-0.5e+2}}"#
        let v = try JSONValue.parse(text)
        #expect(v.object?.members.map(\.key) == ["b", "a", "c"])
        #expect(v["a"]?.array?[3] == .string("x\n\u{01}é😀"))
        #expect(v.json == #"{"b":1,"a":[true,false,null,"x\n\u0001é😀"],"c":{"d":-0.5e+2}}"#)
        #expect(try JSONValue.parse(#""\ud83d\ude00""#) == .string("😀"))
        #expect(try JSONValue.parse(#""a\/b""#).json == #""a/b""#)
    }

    @Test(arguments: ["", "{", "[1,]", "{\"a\"}", "01", "1.", "tru", "\"\\ud83d\"", "\"a\nb\"", "{} x", "\"\\x\""])
    func rejects(_ text: String) {
        #expect(throws: JSONError.self) { try JSONValue.parse(text) }
    }

    @Test func objectsDropNilMembers() {
        let o = JSONObject(["a": .string("x"), "b": nil, "c": .number("2")])
        #expect(JSONValue.object(o).json == #"{"a":"x","c":2}"#)
    }
}

struct LineReaderTests {
    @Test func splitsAndKeepsPartialLines() throws {
        let fds = try pair()
        defer { close(fds.0) }
        let r = LineReader(fd: fds.0)
        try writeAll(fds.1, Array("{\"a\":1}\r\n{\"b\"".utf8))
        #expect(try r.readLine(timeout: lineTimeout) == Array(#"{"a":1}"#.utf8))
        #expect(r.next() == nil)
        try writeAll(fds.1, Array(":2}\n".utf8))
        #expect(try r.readLine(timeout: lineTimeout) == Array(#"{"b":2}"#.utf8))
        close(fds.1)
        #expect(try r.readLine(timeout: lineTimeout) == nil)
    }

    @Test func aLineTooLongIsAnError() throws {
        let fds = try pair()
        defer { close(fds.0); close(fds.1) }
        let r = LineReader(fd: fds.0, maxLine: 16)
        try writeAll(fds.1, Array(String(repeating: "x", count: 40).utf8))
        #expect(throws: IOError.lineTooLong) {
            while true { _ = try r.fill() }
        }
    }

    @Test func socketPathsThatCantBeOne() {
        #expect(connectUnix("/tmp/" + String(repeating: "x", count: 120)) == nil)
        #expect(connectUnix("") == nil)
        #expect(connectUnix("/nonexistent/dott.sock") == nil)
    }
}
