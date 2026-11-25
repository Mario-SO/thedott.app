#if os(macOS)
import DottMCP
import Foundation
import Observation

/// Connecting an agent's command-line app to Dott as an MCP server, in one
/// click. Two clients, each with its own `shared`-style instance:
///
/// - **Claude Code** (`claudeCode`): `claude mcp add --scope user dott --
///   <dott> mcp`. Whether it's connected comes from Claude Code's user
///   config (`~/.claude.json`, `mcpServers.dott`), read and never written:
///   `claude mcp get` would start `dott mcp` to check its health, and that
///   would show up as a connected agent for a moment.
/// - **Codex** (`codex`): `codex mcp add dott -- <dott> mcp`, written to
///   `$CODEX_HOME/config.toml` (`~/.codex`). Whether it's connected comes
///   from `codex mcp get dott --json`, which reads the config without
///   starting the server, so no TOML is parsed here.
///
/// Disconnecting is the client's `mcp remove`. Settings ▸ Agents shows
/// `state` and calls these methods, and offers the same commands for copying.
///
/// Connected, the client also gets Dott's skill (`AgentSkill`), kept
/// pointing at this copy's `dott` on every check and removed with the server.
/// This only tells the agent where Dott is. It still signs in to its own
/// account, in its own app; we never see it.
@MainActor @Observable
public final class AgentClientConnection {
    /// What differs between the agents we connect.
    public struct Client: Sendable {
        public enum Kind: Sendable { case claudeCode, codex }
        public let kind: Kind
        /// "Claude Code": the row's title and the subject of messages.
        public let name: String
        /// The binary, as typed in Terminal.
        public let command: String
        /// Its own installer, shown when it's missing.
        public let installCommand: String
        public let installPage: URL
        /// `mcp add` for the `dott` at a path.
        let addArguments: @Sendable (String) -> [String]
        let removeArguments: [String]
        /// `mcp add` refuses a name that's taken (Claude Code), so replacing
        /// an entry removes it first. Codex's replaces it in place, and
        /// removing first would lose the entry if the add then failed.
        let removesBeforeAdding: Bool
        /// Added to the status when Update or Connect rewrites an entry
        /// and loses something.
        public let updateNote: String?

        /// Where its skill goes (`AgentSkill`).
        func skillDirectory(environment: [String: String] = ProcessInfo.processInfo.environment,
                            home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
            switch kind {
            case .claudeCode: AgentSkill.claudeCodeDirectory(environment: environment, home: home)
            case .codex: AgentSkill.codexDirectory(environment: environment, home: home)
            }
        }

        /// The command to paste when there's no binary to run it for you.
        public func addCommand(cliPath: String) -> String {
            ([command] + addArguments(cliPath).map { $0 == cliPath ? ClaudeCodePaths.quotedPath($0) : $0 }).joined(separator: " ")
        }
    }

    public enum State: Equatable, Sendable {
        /// Not checked yet.
        case idle
        /// Finding the binary and reading its config.
        case checking
        /// Not installed on this Mac.
        case missing
        case notConnected
        /// Its entry is there but turned off (Codex's `enabled = false`).
        /// Connect writes it again, turned on.
        case turnedOff
        /// Adding or removing the server.
        case working
        /// `dott` is in the client's user config. `stale`: it runs another
        /// copy's `dott` (a moved app, a dev build).
        case connected(stale: Bool)
        /// One line for people.
        case failed(String)

        public var isConnected: Bool {
            if case .connected = self { true } else { false }
        }

        public var isBusy: Bool { self == .checking || self == .working }
    }

    /// What a client's config says about `dott`.
    enum Entry: Equatable, Sendable {
        case absent
        /// There, but turned off.
        case turnedOff
        /// The command it runs; "" when the entry isn't one we'd have
        /// written (another transport, other arguments), so it's stale.
        case command(String)
        /// The config couldn't be read; one line for people.
        case unreadable(String)
    }

    struct Dependencies {
        /// The client's binary, if there is one.
        var locate: @Sendable () async -> URL?
        /// `dott` in the client's user config, given its binary.
        var entry: @Sendable (URL) async -> Entry
        /// Runs the binary with these arguments: whether it exited 0, and
        /// what it printed (stdout, then stderr).
        var run: @Sendable (URL, [String]) async -> (ok: Bool, output: String)
        /// Our `dott`, which the client runs as `dott mcp`.
        var cliPath: String
        /// Connecting is pointless with agents off; turn them on.
        var enableAgents: @MainActor () -> Void
        /// Writes (or refreshes) the skill for this `dott`.
        var installSkill: @Sendable (String) async -> Void = { _ in }
        /// Removes the skill.
        var removeSkill: @Sendable () async -> Void = {}
    }

    public static let claudeCode = AgentClientConnection(client: .claudeCode)
    public static let codex = AgentClientConnection(client: .codex)
    /// Both, in the order Settings lists them.
    public static var all: [AgentClientConnection] { [claudeCode, codex] }

    /// The server's name in every client.
    nonisolated static let serverName = DottMCP.serverName

    public let client: Client
    public private(set) var state: State = .idle
    @ObservationIgnored private let deps: Dependencies
    @ObservationIgnored private var binary: URL?
    /// Bumped by each check, so an older one can't overwrite a newer one.
    @ObservationIgnored private var generation = 0

    init(client: Client = .claudeCode, dependencies: Dependencies? = nil) {
        self.client = client
        deps = dependencies ?? Self.systemDependencies(client)
    }

    /// The bundled `dott` (Contents/Helpers/dott).
    public nonisolated static var bundledCLIPath: String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/dott").path
    }

    /// The JSON other MCP clients take.
    public nonisolated static func mcpConfig(cliPath: String) -> String {
        let config: [String: Any] = ["mcpServers": [serverName: ["command": cliPath, "args": ["mcp"]]]]
        let data = (try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Checking

    /// Checks once; later calls do nothing until `refresh()`.
    public func start() {
        guard state == .idle else { return }
        refresh()
    }

    /// Finds the binary and reads its config again (Try Again, a pane shown).
    /// Not while adding or removing: that reads the config when it's done.
    public func refresh() {
        guard state != .working else { return }
        generation += 1
        let gen = generation
        state = .checking
        Task {
            let found = await deps.locate()
            guard gen == generation else { return }
            binary = found
            guard let found else {
                state = .missing
                return
            }
            await readConfig(found, gen)
        }
    }

    private func readConfig(_ binary: URL, _ gen: Int) async {
        let entry = await deps.entry(binary)
        guard gen == generation else { return }
        switch entry {
        case .command(let command):
            let stale = !Self.isSamePath(command, deps.cliPath)
            // A connection made before the skill existed gets it now.
            if !stale { await deps.installSkill(deps.cliPath) }
            guard gen == generation else { return }
            state = .connected(stale: stale)
        case .absent:
            state = .notConnected
        case .turnedOff:
            state = .turnedOff
        case .unreadable(let message):
            state = .failed(message)
        }
    }

    // MARK: - Connecting

    /// Adds Dott to the client, for every project. Any older entry
    /// (another copy's path) is replaced. Turns on Allow agents to connect.
    public func connect() {
        guard let binary, !state.isBusy else { return }
        switch state {
        case .notConnected, .turnedOff, .connected(stale: true), .failed: break
        default: return
        }
        deps.enableAgents()
        generation += 1
        let gen = generation
        state = .working
        let cli = deps.cliPath
        let client = client
        Task {
            if client.removesBeforeAdding, case .command = await deps.entry(binary) {
                _ = await deps.run(binary, client.removeArguments)
            }
            let added = await deps.run(binary, client.addArguments(cli))
            guard gen == generation else { return }
            if added.ok {
                await readConfig(binary, gen)
            } else {
                state = .failed(Self.message(added.output, client: client.name, fallback: "\(client.name) couldn't add Dott."))
            }
        }
    }

    /// Removes Dott from the client. Sessions already running keep their
    /// connection until they end (or Settings ▸ Agents disconnects them).
    public func disconnect() {
        guard let binary, state.isConnected else { return }
        generation += 1
        let gen = generation
        state = .working
        let client = client
        Task {
            let removed = await deps.run(binary, client.removeArguments)
            guard gen == generation else { return }
            let gone = removed.ok ? true : await deps.entry(binary) == .absent
            if gone { await deps.removeSkill() }
            guard gen == generation else { return }
            if gone {
                await readConfig(binary, gen)
            } else {
                state = .failed(Self.message(removed.output, client: client.name, fallback: "\(client.name) couldn't remove Dott."))
            }
        }
    }

    /// Try Again after a failure, or after installing the client.
    public func tryAgain() {
        refresh()
    }

    /// One line for people from what a client printed. Codex's errors
    /// ("Error: failed to load …", then "Caused by:" and numbered causes)
    /// give the first cause, which names the file, line and problem, else
    /// the error line itself ("error: …" too, as an old Codex's argument
    /// parser prints it). Otherwise the last line (Claude Code).
    nonisolated static func message(_ output: String, client: String, fallback: String,
                                    home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> String {
        if output == ChildProcess.timedOut { return "\(client) didn't answer." }
        let lines = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let error = lines.first { $0.lowercased().hasPrefix("error: ") }.map { String($0.dropFirst("error: ".count)) }
        if let causedBy = lines.firstIndex(of: "Caused by:"), causedBy + 1 < lines.count {
            // "0: …", "1: …", or one cause without a number.
            let causes = lines[(causedBy + 1)...].map { line -> String in
                var cause = Substring(line)
                if let colon = cause.firstIndex(of: ":"), !cause[..<colon].isEmpty, cause[..<colon].allSatisfy(\.isNumber) { cause = cause[cause.index(after: colon)...] }
                return cause.trimmingCharacters(in: .whitespaces)
            }
            var text = causes[0]
            if !text.contains("/"), let error { text = "\(error): \(text)" } // a cause that names no file keeps its headline
            // An OS error further down is the reason ("Permission denied (os error 13) at path …").
            if let os = causes.dropFirst().last(where: { $0.contains("(os error") }) {
                text += ": " + (os.range(of: " at path ").map { String(os[..<$0.lowerBound]) } ?? os)
            }
            return text.replacingOccurrences(of: home + "/", with: "~/")
        }
        return error ?? lines.last ?? fallback
    }

    /// Whether two paths name the same file (symlinks resolved).
    nonisolated static func isSamePath(_ a: String, _ b: String) -> Bool {
        func normal(_ p: String) -> String { URL(fileURLWithPath: p).resolvingSymlinksInPath().standardizedFileURL.path }
        return a == b || normal(a) == normal(b)
    }

    // MARK: - Claude Code's config

    /// Where Claude Code keeps its user config: `$CLAUDE_CONFIG_DIR/.claude.json`
    /// when that's set, otherwise `~/.claude.json`.
    nonisolated static func configFile(environment: [String: String] = ProcessInfo.processInfo.environment,
                                       home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        (ClaudeCodePaths.configDirectory(environment: environment) ?? home).appendingPathComponent(".claude.json")
    }

    /// `mcpServers.dott.command` in a user config's JSON; nil when it isn't
    /// there or the file doesn't parse. "" for an entry we wouldn't have
    /// written (not `dott mcp`), so it shows as stale.
    nonisolated static func configuredCommand(in data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = root["mcpServers"] as? [String: Any],
              let server = servers[serverName] as? [String: Any] else { return nil }
        guard server["args"] as? [String] == ["mcp"] else { return "" }
        return server["command"] as? String ?? ""
    }

    // MARK: - Codex's config

    /// What `codex mcp get dott --json` said (stdout, then stderr). A
    /// missing entry exits 1 with "No MCP server named …"; any other failure
    /// (a config.toml that doesn't parse, a CODEX_HOME that isn't there) is
    /// shown, not taken for "not connected". A disabled entry is
    /// `turnedOff`: Connect writes it again, enabled.
    nonisolated static func codexEntry(ok: Bool, output: String) -> Entry {
        guard ok else {
            if output.contains("No MCP server named") { return .absent }
            return .unreadable(message(output, client: "Codex", fallback: "Codex couldn't read its settings."))
        }
        guard let server = firstJSONObject(in: output) else { return .unreadable("Codex's answer couldn't be read.") }
        if server["enabled"] as? Bool == false { return .turnedOff }
        guard let transport = server["transport"] as? [String: Any],
              transport["type"] as? String == "stdio",
              transport["args"] as? [String] == ["mcp"],
              let command = transport["command"] as? String else { return .command("") }
        return .command(command)
    }

    /// Any `codex` run makes `<home>/tmp`: with no `~/.codex` yet there's
    /// nothing to read, and only Connect may create it. A `$CODEX_HOME`
    /// that's missing is Codex's to report, so it still runs.
    nonisolated static func codexHasNothingToRead(environment: [String: String] = ProcessInfo.processInfo.environment,
                                                  home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        (environment["CODEX_HOME"] ?? "").isEmpty
            && !FileManager.default.fileExists(atPath: AgentSkill.codexHome(environment: environment, home: home).path)
    }

    /// The JSON object at the start of `text`, before any warnings Codex
    /// printed to stderr after it.
    private nonisolated static func firstJSONObject(in text: String) -> [String: Any]? {
        guard let start = text.firstIndex(of: "{") else { return nil }
        let body = text[start...]
        var end = body.startIndex
        while let close = body[end...].firstIndex(of: "}") {
            end = body.index(after: close)
            if let object = try? JSONSerialization.jsonObject(with: Data(body[..<end].utf8)) as? [String: Any] { return object }
        }
        return nil
    }

    // MARK: - The real machine

    private static func systemDependencies(_ client: Client) -> Dependencies {
        let isCodex = client.kind == .codex
        return Dependencies(
            locate: { isCodex ? await AgentClientLocator.codex() : await AgentClientLocator.claude() },
            entry: { binary in
                if isCodex {
                    if codexHasNothingToRead() { return .absent }
                    let result = await ChildProcess.run(binary, ["mcp", "get", serverName, "--json"], timeout: 30)
                    return codexEntry(ok: result.ok, output: result.output)
                }
                return await Task.detached(priority: .userInitiated) {
                    (try? Data(contentsOf: configFile())).flatMap(configuredCommand(in:)).map(Entry.command) ?? .absent
                }.value
            },
            run: { binary, arguments in
                await ChildProcess.run(binary, arguments, timeout: 30)
            },
            cliPath: bundledCLIPath,
            enableAgents: { AgentService.shared.setEnabled(true) },
            installSkill: { cli in
                _ = await Task.detached(priority: .utility) { AgentSkill.install(cliPath: cli, in: client.skillDirectory()) }.value
            },
            removeSkill: {
                await Task.detached(priority: .utility) { AgentSkill.remove(in: client.skillDirectory()) }.value
            }
        )
    }
}

extension AgentClientConnection.Client {
    public static let claudeCode = Self(
        kind: .claudeCode,
        name: "Claude Code",
        command: "claude",
        installCommand: "curl -fsSL https://claude.ai/install.sh | bash",
        installPage: URL(string: "https://code.claude.com/docs/en/setup")!,
        addArguments: { ["mcp", "add", "--scope", "user", AgentClientConnection.serverName, "--", $0, "mcp"] },
        removeArguments: ["mcp", "remove", "--scope", "user", AgentClientConnection.serverName],
        removesBeforeAdding: true,
        updateNote: nil
    )

    /// OpenAI's Codex, the person's own (`~/.codex`, or `$CODEX_HOME`).
    /// `mcp add` replaces an existing entry, the whole table, and is always
    /// global; there's no option to keep keys added by hand.
    public static let codex = Self(
        kind: .codex,
        name: "Codex",
        command: "codex",
        installCommand: AgentClientLocator.hasHomebrew ? "brew install --cask codex" : "npm install -g @openai/codex",
        installPage: URL(string: "https://developers.openai.com/codex/cli")!,
        addArguments: { ["mcp", "add", AgentClientConnection.serverName, "--", $0, "mcp"] },
        removeArguments: ["mcp", "remove", AgentClientConnection.serverName],
        removesBeforeAdding: false,
        updateNote: "It drops settings you added to its entry."
    )
}

/// Finds `claude` and `codex`: their installers' places, Homebrew, npm and
/// friends, then the login shell's PATH.
enum AgentClientLocator {
    static func claudeCandidates(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [
            ".local/bin/claude",
            ".claude/local/claude",
        ].map { home.appendingPathComponent($0) } + [
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
        ].map { URL(fileURLWithPath: $0) } + [
            ".npm-global/bin/claude",
            ".local/share/mise/shims/claude",
            "Library/pnpm/claude",
            ".bun/bin/claude",
        ].map { home.appendingPathComponent($0) }
    }

    static func codexCandidates(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
            "/Applications/Codex.app/Contents/Resources/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
        ].map { URL(fileURLWithPath: $0) } + [
            ".codex/packages/standalone/current/bin/codex",
            ".codex/packages/standalone/current/codex",
            ".npm-global/bin/codex",
            ".local/bin/codex",
            ".local/share/mise/shims/codex",
            "Library/pnpm/codex",
            ".bun/bin/codex",
        ].map { home.appendingPathComponent($0) }
    }

    static var hasHomebrew: Bool {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].contains { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func claude() async -> URL? { await locate(claudeCandidates(), command: "claude") }
    static func codex() async -> URL? { await locate(codexCandidates(), command: "codex") }

    private static func locate(_ candidates: [URL], command: String) async -> URL? {
        let fm = FileManager.default
        if let found = candidates.first(where: { fm.isExecutableFile(atPath: $0.path) }) { return found }
        return await ChildProcess.shellLookup(command).flatMap { fm.isExecutableFile(atPath: $0.path) ? $0 : nil }
    }
}
#endif
