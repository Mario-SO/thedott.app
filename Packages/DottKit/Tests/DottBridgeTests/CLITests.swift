import Darwin
import DottMCP
import Foundation
import Testing
@testable import DottBridge

struct ArgsTests {
    static let opts = ArgSpec(
        positional: ["first", "second"], required: ["first"],
        options: ["count": .integer, "dry-run": .flag], short: ["n": "count"])

    @Test func flagsValuesPositionalsAndDoubleDash() throws {
        let a = try Self.opts.parse(["--dry-run", "x", "-n", "3"])
        #expect(a.flag("dry-run"))
        #expect(a.text("first") == "x")
        #expect(a.text("second") == nil)
        #expect(a.integer("count") == 3)

        let b = try Self.opts.parse(["--count=7", "--", "-x", "y"])
        #expect(b.text("first") == "-x")
        #expect(b.text("second") == "y")
        #expect(b.integer("count") == 7)
        #expect(!b.flag("dry-run"))
        #expect(try Self.opts.parse(["-"]).text("first") == "-")
    }

    @Test(arguments: [
        (["x", "--dry"], ArgsError(kind: .unknownOption, arg: "--dry")),
        (["x", "-q"], ArgsError(kind: .unknownOption, arg: "-q")),
        (["x", "-n3"], ArgsError(kind: .unknownOption, arg: "-n3")),
        (["x", "--dry-run=yes"], ArgsError(kind: .unexpectedArgument, arg: "--dry-run=yes")),
        (["x", "--count"], ArgsError(kind: .missingValue, arg: "--count")),
        (["x", "--count", "many"], ArgsError(kind: .invalidValue, arg: "--count", value: "many")),
        (["x", "y", "z"], ArgsError(kind: .unexpectedArgument, arg: "z")),
        ([], ArgsError(kind: .missingArgument, arg: "first")),
    ])
    func errors(argv: [String], expected: ArgsError) {
        #expect(throws: expected) { try Self.opts.parse(argv) }
    }

    @Test func subcommandOptions() throws {
        let add = try Command.add.spec.parse(["Call", "the", "bank", "--list", "Errands", "--at=09:30", "--day", "2026-12-01"])
        #expect(add.text("title") == "Call the bank")
        #expect(Shorthand.todo(add).tool == "create_todo")
        #expect(Shorthand.todo(add).arguments == #"{"title":"Call the bank","list":"Errands","day":"2026-12-01","start":"09:30"}"#)
        let plain = try Command.add.spec.parse(["--", "-5 push-ups"])
        #expect(Shorthand.todo(plain).arguments == #"{"title":"-5 push-ups"}"#)
        #expect(throws: ArgsError(kind: .missingArgument, arg: "title")) { try Command.add.spec.parse(["--list", "x"]) }

        #expect(Shorthand.agenda(try Command.today.spec.parse([])).arguments == "{}")
        #expect(Shorthand.agenda(try Command.today.spec.parse(["--days", "3"])) == ("get_agenda", #"{"days":3}"#))
        #expect(throws: ArgsError(kind: .invalidValue, arg: "--days", value: "lots")) {
            try Command.today.spec.parse(["--days", "lots"])
        }

        let note = try Command.note.spec.parse(["Ideas", "-f", "-"])
        #expect(note.text("file") == "-")
        #expect(Shorthand.note(note, body: "a\n\"b\"").arguments == #"{"title":"Ideas","body":"a\n\"b\""}"#)
        #expect(throws: ArgsError(kind: .unexpectedArgument, arg: "more")) { try Command.note.spec.parse(["Ideas", "more"]) }

        let call = try Command.call.spec.parse(["get_agenda"])
        #expect(call.text("name") == "get_agenda" && call.text("json") == nil)
        #expect(throws: ArgsError(kind: .unexpectedArgument, arg: "x")) { try Command.mcp.spec.parse(["x"]) }
    }

    @Test func helpers() {
        #expect(firstSentence("Your agenda. Todos and events.") == "Your agenda.")
        #expect(firstSentence("Adds a todo.") == "Adds a todo.")
        let prop = try! JSONValue.parse(#"{"type":"string","enum":["low","high"],"description":"How urgent"}"#).object!
        #expect(argumentLine("priority", prop, required: true) == "- priority (low|high, required): How urgent\n")
    }
}

/// Runs `dott` in-process with pipes for stdin, stdout and stderr.
func runCLI(_ args: [String], socket: String = "/nonexistent/dott.sock", stdin: String = "") throws -> (code: Int32, out: String, err: String) {
    var input: [Int32] = [-1, -1], output: [Int32] = [-1, -1], errors: [Int32] = [-1, -1]
    guard pipe(&input) == 0, pipe(&output) == 0, pipe(&errors) == 0 else { throw TestFailure(description: "pipe") }
    try writeAll(input[1], Array(stdin.utf8))
    close(input[1])
    let code = DottCLI.main(
        arguments: ["dott"] + args, environment: ["HOME": "/nonexistent", "DOTT_AGENT_SOCKET": socket],
        input: input[0], output: output[1], errors: errors[1])
    close(input[0])
    close(output[1])
    close(errors[1])
    defer { close(output[0]); close(errors[0]) }
    func all(_ fd: Int32) throws -> String {
        let r = LineReader(fd: fd)
        var text = ""
        while let line = try r.readLine(timeout: lineTimeout) { text += String(decoding: line, as: UTF8.self) + "\n" }
        return text
    }
    return (code, try all(output[0]), try all(errors[0]))
}

/// A fake app on `path` for one client: answers each request with
/// `answer(method, params)` as its result (nil: no reply), and returns
/// every line it got.
func fakeApp(_ server: Int32, answer: @escaping @Sendable (String, JSONValue?) -> String?) -> Background<[String]> {
    Background {
        var lines: [String] = []
        guard let fd = try? acceptOne(server) else { return lines }
        defer { close(fd) }
        let r = LineReader(fd: fd)
        while let line = try? r.readLine(timeout: lineTimeout) {
            let text = String(decoding: line, as: UTF8.self)
            lines.append(text)
            guard let msg = try? JSONValue.parse(text), let method = msg["method"]?.string, let id = msg["id"] else { continue }
            if let result = answer(method, msg["params"]) {
                try? writeLine(fd, #"{"jsonrpc":"2.0","method":"notifications/message","params":{}}"#)  // skipped by the client
                try? writeLine(fd, #"{"jsonrpc":"2.0","id":\#(id.json),"result":\#(result)}"#)
            }
        }
        return lines
    }
}

let toolsJSON = #"""
    {"tools":[
     {"name":"get_agenda","description":"Your agenda. Todos and events.","inputSchema":{"type":"object","properties":{"date":{"type":"string","description":"YYYY-MM-DD"},"days":{"type":"integer"}}}},
     {"name":"create_todo","description":"Adds a todo.","inputSchema":{"type":"object","properties":{"title":{"type":"string","description":"What to do"},"priority":{"type":"string","enum":["low","high"]}},"required":["title"]}}
    ]}
    """#.replacingOccurrences(of: "\n", with: "")

@Sendable func answer(_ method: String, _ params: JSONValue?) -> String? {
    switch method {
    case "initialize": return #"{"protocolVersion":"2025-06-18","instructions":"Dott keeps notes and todos."}"#
    case "tools/list": return toolsJSON
    case "tools/call":
        if params?["name"]?.string == "get_agenda" {
            return #"{"content":[{"type":"text","text":"Today: nothing."}]}"#
        }
        if params?["name"]?.string == "create_todo" {
            return #"{"content":[{"type":"text","text":"Added \#(params?["arguments"]?["title"]?.string ?? "").\n"}]}"#
        }
        return #"{"content":[{"type":"text","text":"No such tool."}],"isError":true}"#
    default: return nil
    }
}

struct CLITests {
    @Test func usageAndVersion() throws {
        let none = try runCLI([])
        #expect(none.code == 2 && none.err.hasPrefix("usage: dott <command>"))
        let help = try runCLI(["help"])
        #expect(help.code == 0 && help.out == Command.usage)
        #expect(try runCLI(["version"]) == (0, "dott \(DottMCP.version)\n", ""))
        let unknown = try runCLI(["frobnicate"])
        #expect(unknown.code == 2 && unknown.err.hasPrefix("dott: unknown command `frobnicate`"))
        let bad = try runCLI(["today", "--days", "lots"])
        #expect(bad == (2, "", "dott today: --days needs a number, not `lots`\nusage: dott today [--days N]\n"))
        #expect(try runCLI(["call", "get_agenda", "[1]"]).code == 2)
        #expect(try runCLI(["call", "get_agenda", "{"]).code == 2)
        #expect(try runCLI(["note", "x", "--body", "a", "-f", "b"]).code == 2)
        #expect(try runCLI(["note", "x", "-f", "/nonexistent/body.txt"]).code == 2)
        #expect(try runCLI(["mcp", "extra"]).code == 2)
    }

    @Test func theAppUnreachable() throws {
        let r = try runCLI(["tools"], socket: tempSocketPath("none"))
        #expect(r.code == 3)
        #expect(r.err.contains("dott: can't reach Dott at /tmp/dott-none-"))
        #expect(r.err.contains(DottMCP.offlineNote))
    }

    @Test func toolsGuideAndCalls() throws {
        let path = tempSocketPath("cli")
        defer { unlink(path) }
        let server = try listen(path)
        defer { close(server) }

        var app = fakeApp(server, answer: answer)
        let tools = try runCLI(["tools"], socket: path)
        #expect(tools == (0, "get_agenda       Your agenda.\ncreate_todo      Adds a todo.\n", ""))
        let seen = try app.wait()
        #expect(seen.count == 3)
        #expect(seen[0].contains(#""method":"initialize","params":{"protocolVersion":"\#(DottMCP.protocolVersions[0])","capabilities":{},"clientInfo":{"name":"dott","title":"dott CLI","version":"\#(DottMCP.version)"}}"#))
        #expect(seen[1] == #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        #expect(seen[2].contains(#""method":"tools/list""#))

        app = fakeApp(server, answer: answer)
        let guide = try runCLI(["guide"], socket: path)
        _ = try app.wait()
        #expect(guide.code == 0)
        #expect(guide.out.hasPrefix("# Dott, for agents\n\nDott keeps notes and todos.\n\nFrom the shell:"))
        #expect(guide.out.contains("\n### get_agenda\nYour agenda. Todos and events.\n- date (string): YYYY-MM-DD\n- days (integer)\n"))
        #expect(guide.out.hasSuffix("\n### create_todo\nAdds a todo.\n- title (string, required): What to do\n- priority (low|high)\n"))

        app = fakeApp(server, answer: answer)
        #expect(try runCLI(["today"], socket: path) == (0, "Today: nothing.\n", ""))
        #expect(try app.wait().last?.contains(#""params":{"name":"get_agenda","arguments":{}}"#) == true)

        app = fakeApp(server, answer: answer)
        #expect(try runCLI(["add", "Call", "the", "bank", "--day", "2026-12-01"], socket: path) == (0, "Added Call the bank.\n", ""))
        #expect(try app.wait().last?.contains(#""arguments":{"title":"Call the bank","day":"2026-12-01"}"#) == true)

        app = fakeApp(server, answer: answer)
        #expect(try runCLI(["note", "Ideas", "-f", "-"], socket: path, stdin: "line one\nline two\n").code == 1)
        #expect(try app.wait().last?.contains(#""name":"create_note","arguments":{"title":"Ideas","body":"line one\nline two\n"}"#) == true)

        app = fakeApp(server, answer: answer)
        #expect(try runCLI(["call", "nope", #"{"a":1}"#], socket: path) == (1, "", "No such tool.\n"))
        _ = try app.wait()
    }
}
