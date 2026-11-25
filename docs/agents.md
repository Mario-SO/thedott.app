# Agents

Agents such as Claude Code and Codex can read and change your todos, notes, lists and calendar in Dott, over MCP. It's off until you turn on **Settings ▸ Agents ▸ Allow agents to connect** (Mac only). The app then listens on a Unix socket at `~/Library/Application Support/Dott/agent.sock`, which only your user can open. Set `DOTT_AGENT_SOCKET` to use a different path, for both the app and `dott` (both also follow `DOTT_SUPPORT_DIR`, putting `agent.sock` there). Nothing listens on the network.

**Connect Claude Code** in Settings ▸ Agents. It turns agents on, runs the command below, and adds a small skill (`~/.claude/skills/dott/SKILL.md`, under `$CLAUDE_CONFIG_DIR` when that's set) that tells Claude Code when to use Dott and to run `dott guide` from a shell. Disconnecting removes both. Whether it's connected comes from Claude Code's user config (`~/.claude.json`, `mcpServers.dott`), which Dott reads and never writes; it never runs `claude mcp get`, which would start `dott mcp` and show up as a connected agent. To do it by hand:

```sh
claude mcp add --scope user dott -- "/Applications/Dott.app/Contents/Helpers/dott" mcp
```

**Connect Codex** in Settings ▸ Agents the same way. It runs the command below, which writes `[mcp_servers.dott]` to your `~/.codex/config.toml` (`$CODEX_HOME` when the app sees it set), and adds the same skill at `~/.codex/skills/dott/SKILL.md`. Whether it's connected comes from `codex mcp get dott --json`, which doesn't start the server; with no `~/.codex` yet, nothing is run, since any `codex` command creates that folder. An entry with `enabled = false` shows as turned off; Connect writes it again, enabled. Codex's `mcp add` replaces the whole table, so Update and Connect drop keys you added to it by hand; the row says so. By hand:

```sh
codex mcp add dott -- "/Applications/Dott.app/Contents/Helpers/dott" mcp
```

A connection made by another copy of Dott (a moved app, a dev build) shows **Update**, which points it at this copy. Only a skill Dott wrote (it carries a marker comment) is ever updated or removed.

For other MCP clients, use this config:

```json
{
  "mcpServers": {
    "dott": {
      "command": "/Applications/Dott.app/Contents/Helpers/dott",
      "args": ["mcp"]
    }
  }
}
```

`dott mcp` is an MCP stdio server; the protocol itself is implemented in the app. If you start the agent before Dott, the agent sees an empty tool list until Dott is running with agents allowed, then the tools appear.

## Consent

Turning on **Allow agents to connect** is the consent, and it's broad: every agent that connects can then read and change your todos, notes and lists as you would, and your calendar events if Dott may see your calendar. There's no per-item grant.

- **Deleting is a second opt-in.** **Settings ▸ Agents ▸ Let agents delete things** is off by default, and turning it on shows a warning first. While it's off, `delete_todo`, `delete_note` and `delete_event` refuse and tell the agent to ask you (to finish a todo, agents mark it done instead). Turning it off disconnects nobody; their next delete is refused.
- **Calendar access is Dott's, not the agent's.** Calendar tools work only once you've allowed Dott Calendar access (Settings ▸ General). Until then they tell the agent to ask you to open Dott and allow it; `get_agenda` still lists your todos.
- **Everything an agent creates or changes is marked.** A todo or note an agent touched records the agent's name, and the todo's row shows its mark (Claude, Codex).
- **Settings ▸ Agents lists connected agents.** **Disconnect** stops that agent now: its running call is cancelled, nothing queued runs, and it gets no more replies. Dott then refuses that agent process until Dott quits, and `dott mcp` is told why (`notifications/dott/disconnected`) and stops reconnecting, so the agent sees its tools go and can tell you. To let it back, restart the agent (or its MCP server). Agents you start later still connect while **Allow agents to connect** is on; turn that off to refuse every agent. **Disconnect All** does it for each.
- **The activity log** keeps the last 200 agent calls in memory until you quit: which agent, which tool, and what happened in outline ("created todo (23 chars) on 2026-11-26", ids). It never records what agents wrote or read: no titles, note text, details or event names.

## What an agent can reach

- **Your todos, notes and lists**, all of them, in Dott's store (and so, with iCloud on, on your other devices once it syncs).
- **Your calendars**, the ones on this Mac (iCloud, Google, Exchange and others in System Settings ▸ Internet Accounts), once you've allowed Dott Calendar access: to read events and add or change them in calendars that allow it. Changes reach your other devices, and the people you share those calendars with.
- **Deleting** todos, notes and events, only once you turn on Let agents delete things.
- **Nothing else**: not Settings, not files, not other apps, not the network.

## Tools

`dott guide` prints every tool and its arguments, from the app's own definitions (`Packages/DottKit/Sources/DottAgent/Resources/tools.json`), so it's always current; `dott tools` lists them one line each. In short:

- **Agenda:** `get_agenda` (`date`, `days` 1–14): each day's events (time, title, calendar, location, id) and todos (done or open, time, list, id), plus overdue open todos and the inbox's count when the range includes today. Start here.
- **Todos:** `list_todos` (`list`, `status` open/done/all, `day` YYYY-MM-DD/today/tomorrow/inbox, `query`, `limit`), `create_todo` (`title`, `details`, `list`, `day`, `start`, `duration_minutes`, `priority` 0–3), `update_todo` (`id` and any of those, plus `done`; `day: ""` moves it back to the inbox), `delete_todo`.
- **Notes:** `list_notes` (`query`, `list`, `limit`), `read_note`, `create_note` (`title`, `body`, `list`, `pinned`), `update_note` (`title`, `body` to replace, `append` to add to the end, `pinned`, `list`), `delete_note`.
- **Lists:** `list_lists`, `create_list` (`name`, `color` cobalt/green/violet/amber/red/graphite, `symbol` an SF Symbols name).
- **Calendar:** `list_calendars`, `list_events` (`from`, `to`, `days`, `calendar`), `create_event` (`title`, `start`, `end` or `duration_minutes`, `all_day`, `calendar`, `location`, `notes`), `update_event` (`id` and any of those), `delete_event`. Recurring events change one occurrence.

Dates are `YYYY-MM-DD`, `today` or `tomorrow`. Times are `HH:mm` (24-hour, local) or ISO 8601 (`2026-11-25T14:00`, local unless it carries an offset); `create_event` also takes `today 14:00`, and a start that's a date alone is an all-day event. Replies give moments as ISO 8601 with your UTC offset and the weekday (`2026-11-26T09:00+01:00 (Thursday)`), and every todo, note, list and event with a stable id (`[id: …]`: a UUID for todos, notes and lists, the calendar's own id for events). Replies are concise text, for agents to read; there's no structured content, since Claude Code would show that instead of the text.

Every call's arguments are checked against the tool's schema before it runs: unknown keys, wrong types and missing arguments are errors the agent can read, and a number outside its range is clamped into it. A bad argument changes nothing.

## From a terminal

The `dott` CLI talks to the same server (`make install-cli` symlinks it into `/usr/local/bin`):

```sh
dott mcp                               # the MCP stdio server agents launch
dott guide                             # every tool, its arguments, and tips
dott tools                             # one line per tool
dott today                             # today's agenda
dott call create_todo '{"title":"Call the dentist","day":"tomorrow"}'
dott call get_agenda '{"days":7}'
```

## Protocol

Newline-delimited JSON-RPC 2.0 over the socket, one message per line (MCP's stdio framing), so `dott mcp` relays it byte for byte. The app is the MCP server: it answers `initialize`, `ping`, `tools/list` and `tools/call`, honours `notifications/cancelled` (a cancelled call gets no reply), rejects batches, and never sends requests. Its only notification is `notifications/dott/disconnected`, when you disconnect an agent. `dott mcp` replays the agent's `initialize` when it reconnects (Dott relaunched, agents turned back on) and sends `notifications/tools/list_changed` so the tools reappear. Tool calls on one connection run one at a time, in order, from a queue of at most 32.

## Threat model

The full version is at the top of `Packages/DottKit/Sources/DottAgent/AgentService.swift`. In short:

- **Other users on this Mac** can't connect: the socket is made 0600 before it listens, inside a 0700 folder, and every peer's uid is checked (`getpeereid`) before a byte is read.
- **Remote sites** can't reach it: nothing listens on the network.
- **A misbehaving client** can't exhaust the app: lines over 4 MB end the connection, at most 64 lines wait to be handled and 32 calls to run, replies are written without blocking, and a client that stops reading is disconnected once its unread replies pass 32 MB. Turning agents off never waits on a stuck client.
- **An agent doing more than you meant** (confused, or prompt-injected by something it read) can change anything listed above, so the defenses are consent and visibility: off by default, deleting off by default, the agent's mark on what it changed, the activity log, the server's instructions and the skill telling agents to change only what they were asked to, and Disconnect.
- **Out of scope:** other processes running as you. They can already read Dott's store and drive the UI.
