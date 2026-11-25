import Foundation
import Testing
@testable import DottAgent

/// Connecting Claude Code and Codex: reading their configs, the commands,
/// and the skill.
struct ConnectionTests {
    @Test func readsClaudeCodeConfig() {
        let ours = #"{"mcpServers":{"dott":{"type":"stdio","command":"/Applications/Dott.app/Contents/MacOS/dott","args":["mcp"]}}}"#
        #expect(AgentClientConnection.configuredCommand(in: Data(ours.utf8)) == "/Applications/Dott.app/Contents/MacOS/dott")
        let other = #"{"mcpServers":{"dott":{"command":"/x/dott","args":["serve"]}}}"#
        #expect(AgentClientConnection.configuredCommand(in: Data(other.utf8)) == "")
        #expect(AgentClientConnection.configuredCommand(in: Data(#"{"mcpServers":{}}"#.utf8)) == nil)
        #expect(AgentClientConnection.configuredCommand(in: Data("nope".utf8)) == nil)
        let env = ["CLAUDE_CONFIG_DIR": "/tmp/cc"]
        #expect(AgentClientConnection.configFile(environment: env).path == "/tmp/cc/.claude.json")
        #expect(AgentClientConnection.configFile(environment: [:], home: URL(fileURLWithPath: "/Users/a")).path == "/Users/a/.claude.json")
    }

    @Test func readsCodexAnswers() {
        let ok = #"{"name":"dott","enabled":true,"transport":{"type":"stdio","command":"/A/Dott.app/Contents/MacOS/dott","args":["mcp"]}}"#
        #expect(AgentClientConnection.codexEntry(ok: true, output: ok + "\nWARNING: something") == .command("/A/Dott.app/Contents/MacOS/dott"))
        #expect(AgentClientConnection.codexEntry(ok: true, output: #"{"enabled":false}"#) == .turnedOff)
        #expect(AgentClientConnection.codexEntry(ok: false, output: "Error: No MCP server named 'dott' found.") == .absent)
        let broken = "Error: failed to load configuration\n\nCaused by:\n    0: /Users/a/.codex/config.toml:3:1: invalid key"
        #expect(AgentClientConnection.message(broken, client: "Codex", fallback: "", home: "/Users/a") == "~/.codex/config.toml:3:1: invalid key")
        if case .unreadable = AgentClientConnection.codexEntry(ok: false, output: broken) {} else { Issue.record("a broken config isn't “not connected”") }
        #expect(AgentClientConnection.message("Error: something\nUsage: claude mcp add", client: "Claude Code", fallback: "x") == "something")
    }

    @Test func commands() {
        let path = "/Applications/Dott.app/Contents/MacOS/dott"
        #expect(AgentClientConnection.Client.claudeCode.addCommand(cliPath: path) == #"claude mcp add --scope user dott -- "/Applications/Dott.app/Contents/MacOS/dott" mcp"#)
        #expect(AgentClientConnection.Client.codex.addCommand(cliPath: path) == #"codex mcp add dott -- "/Applications/Dott.app/Contents/MacOS/dott" mcp"#)
        let json = AgentClientConnection.mcpConfig(cliPath: path)
        let parsed = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        let server = (parsed?["mcpServers"] as? [String: Any])?["dott"] as? [String: Any]
        #expect(server?["command"] as? String == path)
        #expect(server?["args"] as? [String] == ["mcp"])
        #expect(!json.contains(#"\/"#))
    }

    @Test func skillInstallsUpdatesAndRemovesOnlyItsOwn() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("dott-skill-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home")
        let dir = AgentSkill.claudeCodeDirectory(environment: [:], home: home)
        #expect(dir.path.hasSuffix("home/.claude/skills/dott"))
        #expect(AgentSkill.codexDirectory(environment: ["CODEX_HOME": "/tmp/cx"], home: home).path == "/tmp/cx/skills/dott")

        #expect(AgentSkill.install(cliPath: "/A/Dott.app/Contents/MacOS/dott", in: dir))
        let text = try String(contentsOf: AgentSkill.file(in: dir), encoding: .utf8)
        #expect(text.hasPrefix("---\nname: dott\ndescription: "))
        #expect(text.contains(AgentSkill.marker))
        #expect(text.contains(#""/A/Dott.app/Contents/MacOS/dott" guide"#))
        // A moved app rewrites it.
        #expect(AgentSkill.install(cliPath: "/B/Dott.app/Contents/MacOS/dott", in: dir))
        #expect(try String(contentsOf: AgentSkill.file(in: dir), encoding: .utf8).contains("/B/Dott.app"))
        AgentSkill.remove(in: dir)
        #expect(!FileManager.default.fileExists(atPath: dir.path))

        // Someone else's skill is left alone.
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: AgentSkill.file(in: dir))
        #expect(!AgentSkill.install(cliPath: "/A/dott", in: dir))
        AgentSkill.remove(in: dir)
        #expect(try String(contentsOf: AgentSkill.file(in: dir), encoding: .utf8) == "mine")
    }

    @MainActor @Test func connectFlowWithFakeClient() async throws {
        final class Calls: @unchecked Sendable {
            let lock = NSLock()
            var runs: [[String]] = []
            var entry: AgentClientConnection.Entry = .absent
            var skill = 0
        }
        let calls = Calls()
        var enabled = false
        let deps = AgentClientConnection.Dependencies(
            locate: { URL(fileURLWithPath: "/usr/bin/claude") },
            entry: { _ in calls.lock.withLock { calls.entry } },
            run: { _, args in
                calls.lock.withLock {
                    calls.runs.append(args)
                    if args.contains("add") { calls.entry = .command("/A/dott") }
                    if args.contains("remove") { calls.entry = .absent }
                }
                return (true, "")
            },
            cliPath: "/A/dott",
            enableAgents: { enabled = true },
            installSkill: { _ in calls.lock.withLock { calls.skill += 1 } },
            removeSkill: { calls.lock.withLock { calls.skill -= 1 } }
        )
        let connection = AgentClientConnection(client: .claudeCode, dependencies: deps)
        connection.refresh()
        await settle(connection)
        #expect(connection.state == .notConnected)
        connection.connect()
        await settle(connection)
        #expect(connection.state == .connected(stale: false))
        #expect(enabled)
        #expect(calls.lock.withLock { calls.runs.last } == ["mcp", "add", "--scope", "user", "dott", "--", "/A/dott", "mcp"])
        #expect(calls.lock.withLock { calls.skill } == 1)

        // Another copy's path is stale; Update removes first (Claude Code), then adds.
        calls.lock.withLock { calls.entry = .command("/Old/dott") }
        connection.refresh()
        await settle(connection)
        #expect(connection.state == .connected(stale: true))
        connection.connect()
        await settle(connection)
        #expect(calls.lock.withLock { Array(calls.runs.suffix(2)) } == [["mcp", "remove", "--scope", "user", "dott"], ["mcp", "add", "--scope", "user", "dott", "--", "/A/dott", "mcp"]])

        connection.disconnect()
        await settle(connection)
        #expect(connection.state == .notConnected)
        #expect(calls.lock.withLock { calls.skill } == 1) // installed twice (connect, update), removed once
    }

    @MainActor private func settle(_ c: AgentClientConnection) async {
        let end = Date().addingTimeInterval(5)
        repeat { try? await Task.sleep(for: .milliseconds(10)) } while c.state.isBusy && Date() < end
    }
}
