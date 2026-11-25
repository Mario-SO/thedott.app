import AppKit
import DottAgent
import DottDesign
import SwiftUI

/// Settings ▸ Agents: the switch for agents, connecting Claude Code, Codex
/// (or any MCP client) from the terminal, who is connected, and what they
/// did. The server is `AgentService` (its threat model is at the top).
struct AgentsSettingsPane: View {
    private var agent: AgentService { AgentService.shared }
    /// The warning before deleting goes on for agents.
    @State private var confirmingDelete = false

    private var cliPath: String { AgentClientConnection.bundledCLIPath }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { agent.enabled }, set: { agent.setEnabled($0) })) {
                    Text("Allow agents to connect")
                    Text("Over a private socket on this Mac, never the network.")
                }
                if agent.enabled {
                    Toggle(isOn: Binding(
                        get: { agent.allowsDelete },
                        set: { on in if on { confirmingDelete = true } else { agent.setAllowsDelete(false) } }
                    )) {
                        Text("Let agents delete things")
                        Text("Todos, notes and calendar events. Off, agents can add and change them but not delete them.")
                    }
                    LabeledContent("Status") {
                        if let problem = agent.problem {
                            Label(problem, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(Dott.red)
                                .lineLimit(3)
                        } else {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(agent.listening ? Dott.green : Dott.inkFaint)
                                    .frame(width: 7, height: 7)
                                Text(agent.listening ? "Listening" : "Off")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } footer: {
                Text("Turning this on lets every agent that connects read and change your todos, notes and lists, and your calendar events if Dott may see your calendar, as you would. Whatever an agent creates or changes carries its mark. Turning this off disconnects every agent.")
                    .foregroundStyle(.secondary)
            }

            Section("Connect an agent") {
                ForEach(AgentClientConnection.all, id: \.client.name) { connection in
                    AgentClientRow(connection: connection, cliPath: cliPath)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Other MCP clients")
                    Text("Add Dott to the client's MCP servers:")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    AgentsCodeBox(text: AgentClientConnection.mcpConfig(cliPath: cliPath))
                }
                .padding(.vertical, 2)
            }

            if !agent.clients.isEmpty {
                Section {
                    ForEach(agent.clients) { client in
                        LabeledContent {
                            Button("Disconnect") { agent.disconnect(client.id) }
                        } label: {
                            Label {
                                Text(client.name)
                                Text("\(client.process) (pid \(client.pid)), since \(client.connectedAt.formatted(date: .omitted, time: .shortened))")
                            } icon: {
                                Image(systemName: "sparkle").foregroundStyle(Dott.accent)
                            }
                        }
                    }
                    HStack {
                        Spacer()
                        Button("Disconnect All") { agent.disconnectAll() }
                    }
                } header: {
                    Text("Connected now")
                } footer: {
                    Text("Disconnect stops an agent at once and keeps it from reconnecting until it's restarted. Agents you start later can still connect while agents are allowed.")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                if agent.activity.isEmpty {
                    Text("Nothing yet").foregroundStyle(.secondary)
                } else {
                    ForEach(agent.activity.reversed()) { entry in
                        AgentActivityRow(entry: entry)
                    }
                    HStack {
                        Spacer()
                        Button("Clear") { agent.clearActivity() }
                    }
                }
            } header: {
                Text("Activity")
            } footer: {
                Text("The last \(AgentService.activityLimit) agent actions, kept in memory until you quit. What agents write (titles, notes, details) is never recorded here.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .alert("Let agents delete things?", isPresented: $confirmingDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Turn On", role: .destructive) { agent.setAllowsDelete(true) }
        } message: {
            Text("""
            Agents could then delete your todos, notes and calendar events for good, whenever they think you asked.

            A confused agent, or one misled by something it read (a web page, an email), could delete things you meant to keep. Deleted calendar events go from your other devices too, and from the calendars of people you share them with. Turn this on only for agents you trust. Every deletion is listed under Activity.
            """)
        }
    }
}

/// One line of the activity log.
private struct AgentActivityRow: View {
    let entry: AgentService.Activity

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: entry.ok ? "checkmark.circle" : "xmark.circle")
                .foregroundStyle(entry.ok ? Color.secondary : Dott.red)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(entry.client) · \(entry.tool)").fontWeight(.medium)
                if !entry.detail.isEmpty {
                    Text(entry.detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
            }
            Spacer()
            Text(entry.date.formatted(date: .omitted, time: .standard))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

/// Claude Code or Codex, connected in one click (`AgentClientConnection`);
/// without the binary on this Mac, the commands to paste once it's installed.
private struct AgentClientRow: View {
    let connection: AgentClientConnection
    let cliPath: String
    @Environment(\.openURL) private var openURL

    var body: some View {
        let state = connection.state
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: connection.client.kind == .claudeCode ? "terminal" : "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Dott.accent)
                    .frame(width: 28, height: 28)
                    .background(Dott.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(connection.client.name)
                    Text(status(state))
                        .font(.callout)
                        .foregroundStyle({ if case .failed = state { Dott.red } else { Color.secondary } }())
                        .lineLimit(4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                trailing(state)
            }
            if state == .missing {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Install it in Terminal").font(.callout).foregroundStyle(.secondary)
                    AgentsCodeBox(text: connection.client.installCommand)
                    Text("Then connect it here (Try Again), or in Terminal").font(.callout).foregroundStyle(.secondary)
                    AgentsCodeBox(text: connection.client.addCommand(cliPath: cliPath))
                }
                .padding(.leading, 40)
            }
        }
        .padding(.vertical, 2)
        // Each time the pane shows: it may have been added or removed in Terminal.
        .onAppear { connection.refresh() }
    }

    private func status(_ state: AgentClientConnection.State) -> String {
        let name = connection.client.name
        return switch state {
        case .idle, .checking: "Checking…"
        case .missing: "Not installed on this Mac"
        case .notConnected: "Not connected. Connecting turns on Allow agents to connect."
        case .working: "Updating \(name)…"
        case .turnedOff: ["Turned off in \(name)'s settings. Connect turns it on.", connection.client.updateNote].compactMap { $0 }.joined(separator: " ")
        case .connected(stale: true): ["Points to another copy of Dott. Update fixes it.", connection.client.updateNote].compactMap { $0 }.joined(separator: " ")
        case .connected: "Connected for all your projects"
        case .failed(let message): message
        }
    }

    @ViewBuilder private func trailing(_ state: AgentClientConnection.State) -> some View {
        switch state {
        case .idle, .checking, .working:
            ProgressView().controlSize(.small)
        case .missing:
            HStack {
                Button("Try Again") { connection.tryAgain() }
                Button("Get \(connection.client.name)") { openURL(connection.client.installPage) }
            }
        case .notConnected, .turnedOff:
            Button("Connect") { connection.connect() }
                .buttonStyle(.borderedProminent)
        case .connected(let stale):
            HStack {
                if stale {
                    Button("Update") { connection.connect() }
                        .buttonStyle(.borderedProminent)
                }
                Button("Disconnect") { connection.disconnect() }
            }
        case .failed:
            Button("Try Again") { connection.tryAgain() }
        }
    }
}

/// Monospaced, selectable text with a copy button.
private struct AgentsCodeBox: View {
    let text: String
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(text)
                .font(DottFont.mono(11, weight: .regular))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.borderless)
            .help("Copy")
            .accessibilityLabel(copied ? "Copied" : "Copy")
        }
        .padding(10)
        .background(Dott.shade, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Dott.hairline))
    }
}
