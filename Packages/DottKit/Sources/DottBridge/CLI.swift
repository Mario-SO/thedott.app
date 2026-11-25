import Darwin
import DottMCP

/// `dott`: Dott from the command line, and the MCP server agents spawn.
///
/// It ships inside the app bundle (`Dott.app/Contents/Helpers/dott`) and talks
/// to the running app. Every subcommand is a thin client of the app's agent
/// socket: the app owns the tools and their checks, so `dott add` and an
/// agent's `create_todo` are the same call.
public enum DottCLI {
    /// Runs `arguments` (argv, program name first) and returns the exit
    /// code: 0, 1 for a tool error or a failure, 2 for bad usage, 3 when the
    /// app can't be reached.
    public static func main(
        arguments: [String],
        environment: [String: String],
        input: Int32 = STDIN_FILENO,
        output: Int32 = STDOUT_FILENO,
        errors: Int32 = STDERR_FILENO
    ) -> Int32 {
        ignoreSIGPIPE()
        let cli = CLI(environment: environment, input: input, output: output, errors: errors)
        let code: Int32
        do {
            code = try cli.run(Array(arguments.dropFirst()))
        } catch {
            code = cli.report(error)
        }
        try? cli.flush()
        return code
    }
}

// MARK: - Commands

struct Command: Sendable {
    var name: String
    var synopsis: String
    var help: String
    var spec: ArgSpec

    static let guide = Command(
        name: "guide", synopsis: "guide",
        help: "how agents use Dott: every tool, its arguments, and tips", spec: ArgSpec())
    static let mcp = Command(
        name: "mcp", synopsis: "mcp",
        help: "MCP server on stdio (what agents spawn)", spec: ArgSpec())
    static let today = Command(
        name: "today", synopsis: "today [--days N]",
        help: "your agenda: todos and events for today, or the next N days",
        spec: ArgSpec(options: ["days": .integer]))
    static let add = Command(
        name: "add", synopsis: "add <title...> [--list L] [--day D] [--at HH:mm]",
        help: "add a todo",
        spec: ArgSpec(
            positional: ["title"], variadic: true, required: ["title"],
            options: ["list": .text, "day": .text, "at": .text]))
    static let note = Command(
        name: "note", synopsis: "note <title> [--body text | -f file]",
        help: "add a note (-f - reads the body from stdin)",
        spec: ArgSpec(
            positional: ["title"], required: ["title"],
            options: ["body": .text, "file": .text], short: ["f": "file"]))
    static let tools = Command(
        name: "tools", synopsis: "tools", help: "the tools the app offers", spec: ArgSpec())
    static let call = Command(
        name: "call", synopsis: "call <tool> [json-arguments]",
        help: #"call any tool, e.g. call get_agenda '{"days":3}'"#,
        spec: ArgSpec(positional: ["name", "json"], required: ["name"]))
    static let version = Command(name: "version", synopsis: "version", help: "", spec: ArgSpec())

    static let all: [Command] = [guide, mcp, today, add, note, tools, call]

    static let usage: String = {
        var text = "usage: dott <command> [options]\nAgents: run `dott guide` first.\n\n"
        for command in all { text += "  \(command.synopsis)\n    \(command.help)\n" }
        return text + """
              version

            Agents must be allowed: Settings ▸ Agents ▸ Allow agents to connect in Dott.
            Socket: $DOTT_AGENT_SOCKET, else agent.sock in $DOTT_SUPPORT_DIR, else
            ~/Library/Application Support/Dott/agent.sock

            """
    }()
}

/// What the shorthands send: the tool and its arguments (JSON).
enum Shorthand {
    static func agenda(_ a: ParsedArgs) -> (tool: String, arguments: String) {
        ("get_agenda", JSONValue.object(JSONObject(["days": a.integer("days").map { .number(String($0)) }])).json)
    }

    static func todo(_ a: ParsedArgs) -> (tool: String, arguments: String) {
        let arguments = JSONObject([
            "title": a.text("title").map(JSONValue.string),
            "list": a.text("list").map(JSONValue.string),
            "day": a.text("day").map(JSONValue.string),
            "start": a.text("at").map(JSONValue.string),
        ])
        return ("create_todo", JSONValue.object(arguments).json)
    }

    static func note(_ a: ParsedArgs, body: String?) -> (tool: String, arguments: String) {
        let arguments = JSONObject([
            "title": a.text("title").map(JSONValue.string),
            "body": body.map(JSONValue.string),
        ])
        return ("create_note", JSONValue.object(arguments).json)
    }
}

// MARK: - Running

enum CLIFailure: Error {
    case unknownCommand
    case usage(ArgsError)
    case notAnObject
    case bodyTwice
    case unreadable(path: String, why: String)
    case unreachable
    case client(ClientError)
    case unexpectedReply
    case writeFailed
}

final class CLI {
    let environment: [String: String]
    let input: Int32
    let output: Int32
    let errors: Int32
    /// Stdout, buffered; flushed before anything goes to stderr.
    private var buffered: [UInt8] = []
    /// The subcommand's name and synopsis, for usage errors.
    var cmd = ""
    var synopsis = ""
    var socket = ""

    init(environment: [String: String], input: Int32, output: Int32, errors: Int32) {
        self.environment = environment
        self.input = input
        self.output = output
        self.errors = errors
    }

    func out(_ text: String) throws(CLIFailure) {
        buffered.append(contentsOf: text.utf8)
        if buffered.count >= 64 * 1024 { try flush() }
    }

    func flush() throws(CLIFailure) {
        defer { buffered.removeAll(keepingCapacity: true) }
        do { try writeAll(output, buffered) } catch { throw .writeFailed }
    }

    /// To stderr, after whatever stdout has buffered.
    func warn(_ text: String) {
        try? flush()
        try? writeAll(errors, Array(text.utf8))
    }

    func run(_ argv: [String]) throws(CLIFailure) -> Int32 {
        guard let first = argv.first else {
            warn(Command.usage)
            return 2
        }
        cmd = first
        let rest = Array(argv.dropFirst())

        if ["help", "--help", "-h"].contains(cmd) {
            try out(Command.usage)
            return 0
        }
        if ["version", "--version"].contains(cmd) {
            _ = try parse(Command.version, rest)
            try out("dott \(DottMCP.version)\n")
            return 0
        }

        // Options are checked, and a note's body read, before anything is sent.
        guard let command = Command.all.first(where: { $0.name == cmd }) else { throw .unknownCommand }
        let a = try parse(command, rest)
        var body: String?
        switch command.name {
        case "call":
            guard case .object = try? JSONValue.parse(a.text("json") ?? "{}") else { throw .notAnObject }
        case "note":
            body = try bodyOf(a)
        default:
            break
        }

        socket = DottMCP.socketPath(environment: environment)
        if command.name == "mcp" {
            return Bridge(socketPath: socket).run()
        }

        let (client, instructions) = try connectClient()
        defer { client.close() }
        switch command.name {
        case "tools": return try printTools(client, guide: nil)
        case "guide": return try printTools(client, guide: instructions)
        case "today":
            let s = Shorthand.agenda(a)
            return try callPrint(client, s.tool, s.arguments)
        case "add":
            let s = Shorthand.todo(a)
            return try callPrint(client, s.tool, s.arguments)
        case "note":
            let s = Shorthand.note(a, body: body)
            return try callPrint(client, s.tool, s.arguments)
        default:  // call
            return try callPrint(client, a.text("name") ?? "", a.text("json") ?? "{}")
        }
    }

    private func parse(_ command: Command, _ rest: [String]) throws(CLIFailure) -> ParsedArgs {
        synopsis = command.synopsis
        do { return try command.spec.parse(rest) } catch { throw .usage(error) }
    }

    /// `note`'s body: `--body`, else the file (`-` for stdin), else none.
    private func bodyOf(_ a: ParsedArgs) throws(CLIFailure) -> String? {
        let inline = a.text("body")
        let file = a.text("file")
        if inline != nil && file != nil { throw .bodyTwice }
        if let inline { return inline }
        guard let file else { return nil }
        let fd = file == "-" ? input : open(file, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw .unreadable(path: file, why: String(cString: strerror(errno))) }
        defer { if file != "-" { close(fd) } }
        let name = file == "-" ? "stdin" : file
        var bytes: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n < 0 {
                if errno == EINTR { continue }
                throw .unreadable(path: name, why: String(cString: strerror(errno)))
            }
            if n == 0 { break }
            bytes += chunk[0..<n]
            if bytes.count > 4 << 20 { throw .unreadable(path: name, why: "larger than 4 MB") }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Every error that ends a run, as a message and an exit code.
    func report(_ error: CLIFailure) -> Int32 {
        switch error {
        case .unknownCommand:
            warn("dott: unknown command `\(cmd)`\n\(Command.usage)")
            return 2
        case .usage(let e):
            switch e.kind {
            case .unknownOption: warn("dott \(cmd): unknown option \(e.arg)\n")
            case .missingValue: warn("dott \(cmd): \(e.arg) needs a value\n")
            case .invalidValue: warn("dott \(cmd): \(e.arg) needs a number, not `\(e.value)`\n")
            case .unexpectedArgument: warn("dott \(cmd): unexpected argument `\(e.arg)`\n")
            case .missingArgument: warn("dott \(cmd): missing <\(e.arg)>\n")
            }
            warn("usage: dott \(synopsis)\n")
            return 2
        case .notAnObject:
            warn(#"dott call: arguments must be a JSON object, like '{"days":3}'"# + "\n")
            return 2
        case .bodyTwice:
            warn("dott note: pass the body with --body or -f, not both\nusage: dott \(Command.note.synopsis)\n")
            return 2
        case .unreadable(let path, let why):
            warn("dott \(cmd): can't read \(path) (\(why))\n")
            return 2
        case .unreachable:
            warn("dott: can't reach Dott at \(socket)\n\(DottMCP.offlineNote)\n")
            return 3
        case .client(.connectionClosed), .client(.io(.readFailed)), .client(.io(.lineTooLong)), .client(.io(.timedOut)):
            warn("dott: Dott closed the connection\n")
            return 1
        case .client(.io(.writeFailed)), .writeFailed:
            warn("dott: a write failed (Dott quit, or the output was closed)\n")
            return 1
        case .unexpectedReply:
            warn("dott: unexpected reply from Dott\n")
            return 1
        }
    }

    // MARK: Talking to the app

    /// Connects and initializes; also returns the server's instructions.
    private func connectClient() throws(CLIFailure) -> (RPCClient, String) {
        guard let fd = connectUnix(socket) else { throw .unreachable }
        let client = RPCClient(fd: fd)
        let params = JSONValue.object(JSONObject([
            "protocolVersion": .string(DottMCP.protocolVersions[0]),
            "capabilities": .object(JSONObject()),
            "clientInfo": .object(JSONObject([
                "name": .string("dott"),
                "title": .string("dott CLI"),
                "version": .string(DottMCP.version),
            ])),
        ]))
        do {
            let reply = try client.request("initialize", params: params.json)
            let instructions = reply["result"]?["instructions"]?.string ?? ""
            try? client.notify("notifications/initialized")
            return (client, instructions)
        } catch {
            client.close()
            throw .client(error)
        }
    }

    private func request(_ client: RPCClient, _ method: String, _ params: String) throws(CLIFailure) -> JSONValue {
        do { return try client.request(method, params: params) } catch { throw .client(error) }
    }

    /// The result object of a successful reply, or nil after printing the
    /// app's error.
    private func resultOf(_ reply: JSONValue) throws(CLIFailure) -> JSONObject? {
        guard let reply = reply.object else { throw .unexpectedReply }
        if let e = reply["error"] {
            let message = e["message"]?.string ?? ""
            warn("dott: \(message.isEmpty ? "error" : message)\n")
            return nil
        }
        guard let result = reply["result"]?.object else { throw .unexpectedReply }
        return result
    }

    /// Prints a tool's text content; exit 1 if the tool reported an error.
    private func callPrint(_ client: RPCClient, _ name: String, _ arguments: String) throws(CLIFailure) -> Int32 {
        let reply = try request(client, "tools/call", #"{"name":\#(jsonQuoted(name)),"arguments":\#(arguments)}"#)
        guard let result = try resultOf(reply) else { return 1 }
        return try printContent(result)
    }

    /// A tool result's text content to stdout (stderr if it's an error).
    private func printContent(_ result: JSONObject) throws(CLIFailure) -> Int32 {
        let isError = result["isError"]?.isTrue ?? false
        for item in result["content"]?.array ?? [] {
            guard let item = item.object else { continue }
            switch item["type"]?.string {
            case "text":
                let text = item["text"]?.string ?? ""
                let line = text.hasSuffix("\n") ? text : text + "\n"
                if isError { warn(line) } else { try out(line) }
            case "image":
                try out("[image omitted]\n")
            default:
                continue
            }
        }
        return isError ? 1 : 0
    }

    private func printTools(_ client: RPCClient, guide instructions: String?) throws(CLIFailure) -> Int32 {
        let reply = try request(client, "tools/list", "{}")
        guard let result = try resultOf(reply) else { return 1 }
        guard let list = result["tools"]?.array else { throw .unexpectedReply }
        if let instructions { return try guide(list, instructions: instructions) }
        for tool in list {
            guard let name = tool["name"]?.string, !name.isEmpty else { continue }
            let padded = name.count < 16 ? name + String(repeating: " ", count: 16 - name.count) : name
            try out("\(padded) \(firstSentence(tool["description"]?.string ?? ""))\n")
        }
        return 0
    }

    /// The server's instructions, then every tool in full: what it does and
    /// each argument, from the app's own definitions (so it can't drift).
    private func guide(_ tools: [JSONValue], instructions: String) throws(CLIFailure) -> Int32 {
        try out("# Dott, for agents\n\n\(instructions)\n\n")
        try out("""
            From the shell: `dott call <tool> '{json}'` calls any tool below;
            `dott today`, `dott add` and `dott note` are shorthands for the common ones.

                dott call get_agenda '{"days":3}'
                dott add Call the bank --day 2026-12-01 --at 09:30

            ## Tools

            """)
        for tool in tools {
            guard let t = tool.object else { continue }
            try out("\n### \(t["name"]?.string ?? "")\n\(t["description"]?.string ?? "")\n")
            guard let schema = t["inputSchema"]?.object, let props = schema["properties"]?.object, !props.isEmpty else {
                continue
            }
            let required = Set((schema["required"]?.array ?? []).compactMap(\.string))
            for p in props.members {
                guard let prop = p.value.object else { continue }
                try out(argumentLine(p.key, prop, required: required.contains(p.key)))
            }
        }
        return 0
    }
}

/// `- name (type|enum, required): description`
func argumentLine(_ name: String, _ prop: JSONObject, required: Bool) -> String {
    var kind = prop["type"]?.string ?? (prop["type"]?.array ?? []).compactMap(\.string).joined(separator: "|")
    if let values = prop["enum"]?.array {
        kind = values.compactMap(\.string).joined(separator: "|")
    }
    let desc = prop["description"]?.string ?? ""
    return "- \(name) (\(kind)\(required ? ", required" : ""))\(desc.isEmpty ? "" : ": ")\(desc)\n"
}

func firstSentence(_ s: String) -> String {
    guard let r = s.firstRange(of: ". ") else { return s }
    return String(s[..<s.index(after: r.lowerBound)])
}
