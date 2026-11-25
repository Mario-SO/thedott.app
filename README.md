# Dott

**Notes, todos and your calendar in one calm app — for Mac, iPad and iPhone. Your AI agents can use it too.**

Clean white (or near-black) surfaces, glass chrome, cobalt as the one accent, and a layer of hand-made details you place yourself: washi tape, ink circles, scribbles, stickers.

- **Today**: one timeline with your calendar events and todos woven together.
- **Calendar**: day, week and month. Drag a todo onto the week to plan it.
- **Notes**: light Markdown, checklists, and decorations.
- **Lists**: todos and notes grouped (Work, Personal, a trip…), plus an Inbox.
- **Your calendars**: events come from Apple Calendar (EventKit), so iCloud, Google and Exchange accounts already work.
- **Sync**: SwiftData over iCloud (CloudKit), once signing is set up (docs/building.md).
- **Built for agents (Mac)**: a local MCP server and the `dott` CLI let Claude Code, Codex and other MCP clients read and plan your day, with your permission. Off until you turn it on. See [docs/agents.md](docs/agents.md).

## Connect Claude Code or Codex

In **Settings ▸ Agents**, turn on **Allow agents to connect** and click **Connect** next to Claude Code or Codex. Or by hand:

```sh
claude mcp add --scope user dott -- "/Applications/Dott.app/Contents/Helpers/dott" mcp
codex mcp add dott -- "/Applications/Dott.app/Contents/Helpers/dott" mcp
```

## Build

Needs Xcode 26+ (macOS/iOS 26 SDKs) and XcodeGen (`brew install xcodegen`).

```sh
make run     # generate the project, build and launch the Mac app
make ios     # build for the iOS simulator
make test    # DottKit tests: models, agent server, CLI bridge
```

`Dott.xcodeproj` is generated from `project.yml`; don't edit it. More in [docs/building.md](docs/building.md).

## Layout

```
project.yml              XcodeGen: DottMac, DottiOS and the dott CLI targets
App/Shared/              SwiftUI screens shared by Mac, iPad and iPhone
  App/                   app entry, AppModel (section, day), root split view / tabs, sidebar
  Today/ Calendar/       today timeline; day, week (drag to plan) and month
  Notes/ Todos/          notes list + editor with decorations; list and inbox screens
  Components/            TodoRow, AgentMark, QuickAddField
App/macOS/               Settings (General, Agents), launch hook that starts the agent server
App/iOS/                 iOS launch hook
Packages/DottKit/
  DottModel              SwiftData models (Area, Todo, Note), DottStore, CalendarService (EventKit)
  DottDesign             tokens, glass, event cards, checkbox, washi tape, ink, stickers (Caveat font, OFL)
  DottMCP                names the app and CLI share: socket path, MCP versions, server info
  DottAgent              MCP server on a private Unix socket, tools, Connect Claude Code / Codex
  DottBridge, dott       the `dott` CLI: `dott mcp` stdio relay, guide, tools, call, today, add, note
docs/                    agents.md, building.md
```

The agent design (socket, wire protocol, consent, Connect buttons, skill) is ported from The Browser.
