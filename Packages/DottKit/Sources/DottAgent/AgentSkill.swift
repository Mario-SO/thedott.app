#if os(macOS)
import DottMCP
import Foundation

/// The skill that comes with connecting an agent (`AgentClientConnection`):
/// `~/.claude/skills/dott/SKILL.md` for Claude Code (under
/// `$CLAUDE_CONFIG_DIR` when that's set), `~/.codex/skills/dott/SKILL.md`
/// for Codex (under `$CODEX_HOME`). The MCP server tells the agent how to
/// use the tools; the skill's description, always in its context, is what
/// makes it reach for Dott when a task is about the user's own todos, notes
/// or calendar, and it teaches agents that use the `dott` CLI instead of MCP
/// (subagents, scripts) where the guide is. Both clients read the same
/// SKILL.md format.
///
/// Thin on purpose: the details are in `dott guide`, which comes from the
/// app's own tool definitions, so the skill can't drift from the tools.
/// It names this copy's `dott`; a moved app rewrites it on the next check.
/// Only a skill we wrote is ever replaced or removed (`marker`).
enum AgentSkill {
    static let name = DottMCP.serverName
    /// In every skill we write, so a folder the user made is left alone.
    static let marker = "<!-- Installed by Dott; it updates and removes this file. -->"

    /// Claude Code's skills folder: `$CLAUDE_CONFIG_DIR/skills` when that's
    /// set, otherwise `~/.claude/skills`.
    static func claudeCodeDirectory(environment: [String: String] = ProcessInfo.processInfo.environment,
                                    home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        let base = ClaudeCodePaths.configDirectory(environment: environment) ?? home.appendingPathComponent(".claude", isDirectory: true)
        return base.appendingPathComponent("skills/\(name)", isDirectory: true)
    }

    /// Codex's skills folder: `$CODEX_HOME/skills` when that's set,
    /// otherwise `~/.codex/skills`. The same home `codex mcp add` writes.
    static func codexDirectory(environment: [String: String] = ProcessInfo.processInfo.environment,
                               home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        codexHome(environment: environment, home: home).appendingPathComponent("skills/\(name)", isDirectory: true)
    }

    /// The person's Codex home: `$CODEX_HOME` when that's set, otherwise
    /// `~/.codex`. A relative `$CODEX_HOME` is from the home folder, where
    /// `ChildProcess` runs `codex`.
    nonisolated static func codexHome(environment: [String: String] = ProcessInfo.processInfo.environment,
                                      home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        environment["CODEX_HOME"].flatMap { path -> URL? in
            if path.isEmpty { return nil }
            return path.hasPrefix("/") ? URL(fileURLWithPath: path, isDirectory: true) : home.appendingPathComponent(path, isDirectory: true)
        }
            ?? home.appendingPathComponent(".codex", isDirectory: true)
    }

    static func file(in directory: URL) -> URL { directory.appendingPathComponent("SKILL.md") }

    /// SKILL.md for the `dott` at `cliPath`.
    static func content(cliPath: String) -> String {
        let dott = ClaudeCodePaths.quotedPath(cliPath)
        return """
        ---
        name: \(name)
        description: Use Dott for the user's own todos, notes and calendar, whenever a task is about their day, schedule, plans, tasks, reminders or notes ("what's on today", "add a todo", "move my 3pm", "note this down", "plan my week"). It reads and changes their real data in the Dott app, including the calendars on their Mac, through the dott MCP tools or the dott command line. Prefer it to other todo, notes or calendar tools unless the user names another one.
        ---

        \(marker)

        # Dott

        Dott is the user's own notes, todos and calendar app on this Mac. Its calendar is the user's real calendar (iCloud, Google, Exchange), shared with their phone and often with other people.

        - **With the dott MCP tools** (get_agenda, list_todos, create_todo, update_todo, list_notes, read_note, create_event, …): use them; their descriptions are the reference.
        - **From a shell**: run `\(dott) guide` once before the first step and follow it. `\(dott) today` shows today's agenda, `\(dott) tools` lists the tools, and `\(dott) call <tool> '<json>'` calls any of them.

        How to work with it:

        1. Start with get_agenda (one day, or `days` for a week) before planning or answering "am I free".
        2. Pass the ids from earlier replies ([id: …]) to update_* and delete_*; never guess them.
        3. Dates are YYYY-MM-DD, "today" or "tomorrow"; times are HH:mm (24-hour, local) or ISO 8601. Replies carry the weekday, so you don't have to work it out.
        4. It's the user's real data: don't delete, move, reschedule or rewrite anything unless they asked for exactly that. To finish a todo, mark it done; to add to a note, append rather than replace its body.
        5. Deleting works only if the user turned on Let agents delete things in Dott's settings. If it's off, tell them; don't work around it.
        6. If calendar tools say Dott has no Calendar access, ask the user to open Dott and allow it.
        7. When you're done, summarise what you created or changed, with titles and days, so the user can check.
        """ + "\n"
    }

    /// Writes the skill for `cliPath`, unless the folder holds a skill we
    /// didn't write. Leaves an identical file alone.
    @discardableResult
    static func install(cliPath: String, in directory: URL) -> Bool {
        let fm = FileManager.default
        let target = file(in: directory)
        let wanted = content(cliPath: cliPath)
        if let existing = try? String(contentsOf: target, encoding: .utf8) {
            guard existing.contains(marker) else { return false }
            if existing == wanted { return true }
        } else if fm.fileExists(atPath: directory.path),
                  ((try? fm.contentsOfDirectory(atPath: directory.path)) ?? []).contains(where: { !$0.hasPrefix(".") }) {
            return false // someone else's folder
        }
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(wanted.utf8).write(to: target, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Removes the skill, if it's ours.
    static func remove(in directory: URL) {
        let target = file(in: directory)
        guard let existing = try? String(contentsOf: target, encoding: .utf8), existing.contains(marker) else { return }
        try? FileManager.default.removeItem(at: target)
        // The folder too, once nothing else is in it.
        if ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).allSatisfy({ $0.hasPrefix(".") }) {
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
#endif
