#if os(macOS)
import AppKit
import DottMCP
import DottModel
import Foundation
import Observation
import SwiftData

/// The agent interface: a local MCP server that lets agents (Claude Code,
/// Codex, any MCP client) read and change the user's todos, notes, lists and
/// calendar, the way the user does in Dott.
///
/// ## Threat model
///
/// What we protect: the user's notes, todos and calendar from other users on
/// the Mac and from remote sites; their data from destruction by an agent
/// unless they allowed it; and the content itself from our own logs.
///
/// What an agent can reach, exactly:
/// - Every todo, note and list in Dott's store, to read, create and change.
///   Turning on Settings ▸ Agents ▸ Allow agents to connect is the consent:
///   an agent then works with them as the user would. Whatever an agent
///   creates or changes is marked with its name (`lastAgent`), which the
///   todo's row shows.
/// - The calendars EventKit gives Dott (the iCloud, Google and Exchange
///   accounts on this Mac), to read and add or change events, only once
///   the user allowed Dott Calendar access; until then calendar tools say
///   to ask the user.
/// - Deleting (todos, notes, events) only once the user turns on Settings
///   ▸ Agents ▸ Let agents delete things (off by default; turning it on
///   shows a warning first). Until then delete_* tools refuse and say how.
/// - Nothing else: no settings, no files, no network, no other app's data.
///
/// Who might attack:
/// - **Other users on the Mac.** The socket is 0600 (set before it
///   listens) inside a 0700 folder, and every connection's peer uid is
///   checked with `getpeereid`; anything but our own uid is dropped before
///   a byte is read.
/// - **A misbehaving client.** Each connection's lines are handled in
///   order through one bounded stream, and its tool calls run one at a
///   time from a bounded queue (`AgentSession`); a peer that floods is
///   refused or disconnected rather than buffered without limit. Lines
///   longer than 4 MB end the connection. Replies are written without
///   blocking, and a peer that stops reading is disconnected once its
///   unread replies pass 32 MB (`AgentConnection.maxQueuedBytes`);
///   disconnecting never waits on it. Arguments are checked against each
///   tool's schema before it runs (`AgentArguments`).
/// - **Remote sites.** Nothing listens on the network; web pages can't
///   reach a Unix socket.
/// - **An agent doing more than the user meant** (a confused or prompt-
///   injected agent, say one that read a malicious web page or email).
///   It can reach everything above, so the defenses are about consent,
///   scope and visibility:
///   - Off by default: no socket exists until the user turns on Allow
///     agents to connect. Turning it off disconnects everyone and deletes
///     the socket.
///   - No deleting without the separate opt-in, and the server's
///     instructions and the skill tell agents to change only what they
///     were asked to.
///   - Disconnect (Settings ▸ Agents) stops that agent at once: its
///     running call is cancelled and nothing queued runs
///     (`AgentSession.halt`). Its process (`AgentPeer`) is refused from
///     then on, until the app quits, and `dott mcp` is told so
///     (`DottMCP.revokedMethod`) and stops reconnecting. A new agent
///     session can still connect while agents are allowed: the switch is
///     the consent, not this.
///   - Visibility: changed todos carry the agent's mark, Settings ▸ Agents
///     lists connected agents, and an in-memory activity log (the last
///     200 calls) says what each did. The log never holds note bodies,
///     titles or other text: lengths, counts, days and ids only.
///
/// Out of scope: processes running as the same user. They can already read
/// Dott's store and drive the UI; the uid check doesn't pretend otherwise.
@MainActor @Observable
public final class AgentService: AgentHost {
    public static let shared = AgentService()

    /// UserDefaults key for "Allow agents to connect".
    public static let enabledKey = "agent.enabled"
    /// UserDefaults key for "Let agents delete things".
    public static let allowDeleteKey = "agent.allowDelete"
    public static let activityLimit = 200

    public struct Client: Identifiable, Equatable, Sendable {
        public let id: UUID
        /// The display name ("Claude Code"), from `initialize`; the
        /// process name until then.
        public var name: String
        public let process: String
        public let pid: Int32
        public let connectedAt: Date
    }

    public struct Activity: Identifiable, Sendable {
        public let id = UUID()
        public let date = Date()
        public let client: String
        public let tool: String
        /// Never the user's content: counts, lengths, days and ids.
        public let detail: String
        public let ok: Bool
    }

    public private(set) var enabled: Bool
    /// Whether delete_todo, delete_note and delete_event may delete. Off
    /// by default; Settings warns before it goes on.
    public private(set) var allowsDelete: Bool
    public private(set) var listening = false
    public private(set) var problem: String?
    public private(set) var clients: [Client] = []
    /// Newest last.
    public private(set) var activity: [Activity] = []

    public let socketPath: String
    /// Whether settings are saved (the app) or kept in memory (tests).
    @ObservationIgnored private let persists: Bool
    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var calendar: CalendarService?
    @ObservationIgnored private var server: AgentSocketServer?
    @ObservationIgnored private var connections: [UUID: AgentConnection] = [:]
    @ObservationIgnored private var sessions: [UUID: AgentSession] = [:]
    /// Peers the user disconnected: refused until the app quits.
    @ObservationIgnored private var revoked: Set<AgentPeer> = []
    @ObservationIgnored private var terminationObserver: (any NSObjectProtocol)?
    /// Lines a connection may have waiting for the main actor. A peer that
    /// gets this far ahead is broken, and is disconnected rather than
    /// buffered without bound.
    static let maxQueuedLines = 64

    private init() {
        // The saved setting only: UserDefaults also reads launch arguments,
        // and `-agent.enabled YES` must not open the socket behind Settings.
        let domain = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        let saved = UserDefaults.standard.persistentDomain(forName: domain)
        enabled = saved?[Self.enabledKey] as? Bool ?? false
        allowsDelete = saved?[Self.allowDeleteKey] as? Bool ?? false
        // The rule the CLI shares (DOTT_AGENT_SOCKET, then DOTT_SUPPORT_DIR).
        socketPath = DottMCP.socketPath()
        persists = true
    }

    /// A service that saves nothing, on its own socket (tests).
    init(socketPath: String, enabled: Bool = false, allowsDelete: Bool = false) {
        self.socketPath = socketPath
        self.enabled = enabled
        self.allowsDelete = allowsDelete
        persists = false
    }

    /// Called at launch (every window's first appearance; only the first
    /// call counts): hands over the store and calendar, and starts
    /// listening if agents are allowed.
    public func configure(container: ModelContainer, calendar: CalendarService) {
        guard self.container == nil else { return }
        self.container = container
        self.calendar = calendar
        if enabled { listen() }
        // Quit removes the socket; a crash leaves it for the next launch to replace.
        if persists, terminationObserver == nil {
            terminationObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
                // queue: .main delivers on the main thread.
                MainActor.assumeIsolated { AgentService.shared.stopListening() }
            }
        }
    }

    public func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        if persists { UserDefaults.standard.set(on, forKey: Self.enabledKey) }
        if on {
            if container != nil { listen() }
        } else {
            stopListening()
        }
    }

    /// Turning it off disconnects nobody: their next delete is refused.
    public func setAllowsDelete(_ on: Bool) {
        allowsDelete = on
        if persists { UserDefaults.standard.set(on, forKey: Self.allowDeleteKey) }
    }

    public var isConnected: Bool { !clients.isEmpty }

    // MARK: - AgentHost

    func world() -> AgentWorld? {
        guard let container, let calendar else { return nil }
        return AgentWorld(context: container.mainContext, calendar: calendar, allowsDelete: allowsDelete)
    }

    /// `initialize` told us who the client is ("Claude Code").
    func identify(_ id: UUID, name: String) {
        guard let i = clients.firstIndex(where: { $0.id == id }), clients[i].name != name else { return }
        clients[i].name = name
    }

    func log(client: String, tool: String, detail: String, ok: Bool) {
        activity.append(Activity(client: client, tool: tool, detail: detail, ok: ok))
        if activity.count > Self.activityLimit { activity.removeFirst(activity.count - Self.activityLimit) }
    }

    public func clearActivity() {
        activity.removeAll()
    }

    // MARK: - Server

    /// Dott's own support folder, which is owner-only like the store.
    private static var defaultDirectory: String {
        (DottMCP.socketPath(environment: [:]) as NSString).deletingLastPathComponent
    }

    private func listen() {
        guard server == nil else { return }
        let dir = (socketPath as NSString).deletingLastPathComponent
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir) {
            try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } else if dir == Self.defaultDirectory {
            // Our own folder: owner-only. An overridden path's folder is
            // the user's choice; leave it.
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir)
        }
        let server = AgentSocketServer(
            path: socketPath,
            onConnection: { [weak self] conn in
                Task { @MainActor in
                    guard let self else { return conn.refuse() }
                    self.accept(conn)
                }
            },
            onRejected: { [weak self] uid in
                Task { @MainActor in self?.log(client: "uid \(uid)", tool: "connect", detail: "rejected: another user", ok: false) }
            }
        )
        do {
            try server.start()
            self.server = server
            listening = true
            problem = nil
        } catch {
            listening = false
            problem = error.localizedDescription
        }
    }

    func stopListening() {
        server?.stop()
        server = nil
        listening = false
        // Off is a pause, not a verdict: agents come back when it's on again.
        for conn in connections.values { conn.disconnect() }
    }

    private func accept(_ conn: AgentConnection) {
        guard enabled, server != nil else { return conn.refuse() }
        attach(conn)
    }

    /// The notification Disconnect sends before closing, which `dott mcp`
    /// takes as "stop reconnecting".
    static let revokedMessage = "The user disconnected this agent in Dott. Its Dott tools are gone for this session; tell the user, who can restart the agent to let it back."

    static var revokedNotice: Data {
        let object: [String: Any] = ["jsonrpc": "2.0", "method": DottMCP.revokedMethod, "params": ["message": revokedMessage]]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])) ?? Data()
    }

    /// Starts a session on an accepted connection, unless its process was
    /// disconnected. Lines go from the connection's reader thread to the
    /// session through one bounded stream, so they're handled in the order
    /// they came. Returns the session's id.
    @discardableResult
    func attach(_ conn: AgentConnection) -> UUID? {
        if let peer = conn.peer, revoked.contains(peer) {
            conn.send(Self.revokedNotice)
            conn.refuse()
            log(client: conn.peerName, tool: "connect", detail: "refused: you disconnected it", ok: false)
            return nil
        }
        let id = conn.id
        let session = AgentSession(id: id, clientName: conn.peerName, host: self) { conn.send($0) }
        connections[id] = conn
        sessions[id] = session
        clients.append(Client(id: id, name: conn.peerName, process: conn.peerName, pid: conn.peerPID, connectedAt: Date()))
        let (lines, input) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .bufferingOldest(Self.maxQueuedLines))
        conn.start(
            onLine: { line in
                if case .dropped = input.yield(line) { conn.disconnect() }
            },
            onClose: { input.finish() }
        )
        Task {
            for await line in lines { session.receive(line) }
            await session.close()
            closed(id)
        }
        return id
    }

    private func closed(_ id: UUID) {
        connections[id] = nil
        sessions[id] = nil
        clients.removeAll { $0.id == id }
    }

    /// Disconnect, from Settings: the agent stops now (its running call
    /// cancelled, nothing queued runs), and its process is refused from now
    /// on (`attach`); `dott mcp` stops reconnecting when told. It doesn't
    /// wait on the peer.
    public func disconnect(_ clientID: UUID) {
        guard let conn = connections[clientID] else { return }
        if let peer = conn.peer { revoked.insert(peer) }
        sessions[clientID]?.halt()
        conn.send(Self.revokedNotice)
        conn.disconnect()
        let name = clients.first { $0.id == clientID }?.name ?? conn.peerName
        log(client: name, tool: "disconnect", detail: "disconnected by you", ok: true)
    }

    /// Settings ▸ Agents ▸ Disconnect All: `disconnect` for each.
    public func disconnectAll() {
        for id in Array(connections.keys) { disconnect(id) }
    }

    /// Whether Disconnect turned `peer` away (tests).
    func isRevoked(_ peer: AgentPeer) -> Bool { revoked.contains(peer) }
}
#endif
