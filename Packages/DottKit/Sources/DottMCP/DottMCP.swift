import Foundation

/// Names the app and the `dott` CLI must agree on. The wire protocol is the one
/// The Browser uses (docs/agents.md): newline-delimited JSON-RPC 2.0 over a
/// private Unix socket, with the app as the MCP server and `dott mcp` as a relay.
public enum DottMCP {
    /// MCP `serverInfo.name`, and the name `claude mcp add` / `codex mcp add` register.
    public static let serverName = "dott"
    public static let serverTitle = "Dott"
    public static let version = "0.1.0"

    /// Newest first is not required: `negotiate` echoes a version the client
    /// asked for when we know it, else answers with the first entry.
    public static let protocolVersions = ["2025-06-18", "2025-11-25", "2025-03-26", "2024-11-05"]

    public static func negotiate(_ requested: String?) -> String {
        if let requested, protocolVersions.contains(requested) { return requested }
        return protocolVersions[0]
    }

    /// Sent by the app to a peer the user disconnected. The bridge then answers
    /// in-flight calls with `revokedNote` and stops reconnecting.
    public static let revokedMethod = "notifications/dott/disconnected"
    public static let revokedNote =
        "The user disconnected this agent from Dott. Restart the agent (or its MCP server) to connect again."

    /// What the bridge says while the app isn't reachable.
    public static let offlineNote =
        "Dott isn't running, or agents are turned off. Open Dott and turn on Settings ▸ Agents ▸ Allow agents to connect; the tools appear as soon as it's listening."

    /// Lines longer than this end the connection (app side). The CLI allows replies up to `maxReplyLine`.
    public static let maxRequestLine = 4 * 1024 * 1024
    public static let maxReplyLine = 64 * 1024 * 1024
    /// A client whose unread replies pass this is disconnected.
    public static let maxQueuedReplyBytes = 32 * 1024 * 1024

    /// The socket's path. Resolution, first match wins:
    /// 1. `DOTT_AGENT_SOCKET` (a leading `~` or `~/` expands to HOME)
    /// 2. `$DOTT_SUPPORT_DIR/agent.sock`
    /// 3. `$HOME/Library/Application Support/Dott/agent.sock`
    /// Empty variables count as unset; trailing slashes are trimmed.
    public static func socketPath(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: String? = nil
    ) -> String {
        let home = nonEmpty(home) ?? nonEmpty(environment["HOME"]) ?? NSHomeDirectory()
        if let explicit = nonEmpty(environment["DOTT_AGENT_SOCKET"]) {
            return trimmed(expandTilde(explicit, home: home))
        }
        if let dir = nonEmpty(environment["DOTT_SUPPORT_DIR"]) {
            return trimmed(expandTilde(dir, home: home)) + "/agent.sock"
        }
        return trimmed(home) + "/Library/Application Support/Dott/agent.sock"
    }

    /// `sun_path` holds 104 bytes including the terminator.
    public static let maxSocketPathBytes = 103

    private static func nonEmpty(_ s: String?) -> String? {
        guard let s, !s.isEmpty else { return nil }
        return s
    }

    private static func expandTilde(_ path: String, home: String) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return trimmed(home) + String(path.dropFirst(1)) }
        return path
    }

    private static func trimmed(_ path: String) -> String {
        var p = path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }
}
