import Darwin
import DottMCP
import DottModel
import Foundation
import Testing
@testable import DottAgent

/// The socket, end to end: a raw Unix socket client talking to a real
/// `AgentService` on a temporary DOTT_SUPPORT_DIR, with an in-memory store.
///
/// Turning away another uid isn't tested: it needs a second user (or root)
/// to connect from. The 0600 mode checked below is what keeps them out in
/// the first place; `getpeereid` is the second check.
@Suite(.serialized)
@MainActor
struct SocketTests {
    /// A fresh 0700 directory with a short path (sun_path holds 104 bytes).
    private func directory() throws -> String {
        var template = Array("/tmp/dott-test-XXXXXX".utf8CString)
        let made = template.withUnsafeMutableBufferPointer { mkdtemp($0.baseAddress!) }
        try #require(made != nil)
        return String(decoding: template.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private func mode(_ path: String) -> mode_t? {
        var st = stat()
        return lstat(path, &st) == 0 ? st.st_mode : nil
    }

    /// One client connection. Used from one task at a time.
    final class RawClient: @unchecked Sendable {
        let fd: Int32
        private var buffer = Data()

        init?(path: String) {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            var addr = sockaddr_un()
            addr.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &addr.sun_path) { buf in
                let bytes = Array(path.utf8)
                buf.copyBytes(from: bytes)
                buf[bytes.count] = 0
            }
            let ok = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            guard ok == 0 else { close(fd); return nil }
            self.fd = fd
        }

        deinit { close(fd) }

        func send(_ lines: String...) {
            let text = lines.map { $0 + "\n" }.joined()
            _ = text.withCString { write(fd, $0, strlen($0)) }
        }

        /// Up to `count` lines, waiting at most `timeout`; fewer at EOF.
        func read(_ count: Int, timeout: TimeInterval = 5) async -> [String] {
            await Task.detached { self.blockingRead(count, timeout) }.value
        }

        private func blockingRead(_ count: Int, _ timeout: TimeInterval) -> [String] {
            var lines: [String] = []
            let deadline = Date().addingTimeInterval(timeout)
            var chunk = [UInt8](repeating: 0, count: 65536)
            while lines.count < count {
                if let nl = buffer.firstIndex(of: 0x0A) {
                    lines.append(String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self))
                    buffer = Data(buffer[(nl + 1)...])
                    continue
                }
                let left = deadline.timeIntervalSinceNow
                guard left > 0 else { break }
                var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                guard poll(&p, 1, Int32(min(left, 0.2) * 1000)) > 0 else { continue }
                let n = Darwin.read(fd, &chunk, chunk.count)
                if n <= 0 { break } // EOF
                buffer.append(chunk, count: n)
            }
            return lines
        }
    }

    private func object(_ line: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]) ?? [:]
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        let end = Date().addingTimeInterval(5)
        while !condition(), Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func endToEnd() async throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let path = DottMCP.socketPath(environment: ["DOTT_SUPPORT_DIR": dir])
        #expect(path == dir + "/agent.sock")

        let container = try DottStore.makeContainer(.inMemory)
        SampleData.seed(container.mainContext)
        let service = AgentService(socketPath: path, enabled: true)
        service.configure(container: container, calendar: CalendarService(samples: SampleData.events))
        #expect(service.listening, "\(service.problem ?? "")")
        let m = try #require(mode(path))
        #expect(m & S_IFMT == S_IFSOCK)
        #expect(m & 0o777 == 0o600)
        #expect(AgentSocketServer.isPrivateSocket(path))

        let client = try #require(RawClient(path: path))
        client.send(
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"claude-code","version":"2"}}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"create_todo","arguments":{"title":"Renew library card","day":"tomorrow"}}}"#
        )
        let replies = await client.read(2)
        try #require(replies.count == 2)
        let initialize = object(replies[0])
        #expect(initialize["id"] as? Int == 1)
        #expect(((initialize["result"] as? [String: Any])?["serverInfo"] as? [String: Any])?["name"] as? String == "dott")
        let call = object(replies[1])
        #expect(call["id"] as? Int == 2)
        let text = (((call["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
        #expect(text.contains("Created todo"))

        let todos = try container.mainContext.fetch(.init(predicate: #Predicate<Todo> { $0.title == "Renew library card" }))
        #expect(todos.first?.lastAgent == "Claude Code")
        #expect(service.clients.map(\.name) == ["Claude Code"])
        #expect(service.clients.first?.pid == getpid())
        let entry = try #require(service.activity.last)
        #expect(entry.client == "Claude Code" && entry.tool == "create_todo" && entry.ok)
        #expect(!entry.detail.contains("library"))

        // Disconnect: the client is told, then the connection closes, and
        // this process is refused from now on.
        let id = try #require(service.clients.first?.id)
        service.disconnect(id)
        let after = await client.read(2, timeout: 2)
        #expect(after.count == 1)
        #expect(object(after.first ?? "")["method"] as? String == DottMCP.revokedMethod)
        await waitUntil { service.clients.isEmpty }
        #expect(service.clients.isEmpty)

        let again = try #require(RawClient(path: path))
        again.send(#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#)
        let refused = await again.read(2, timeout: 2)
        #expect(refused.count == 1)
        #expect(object(refused.first ?? "")["method"] as? String == DottMCP.revokedMethod)
        #expect(service.activity.last?.detail == "refused: you disconnected it")

        // Off: the socket goes.
        service.setEnabled(false)
        #expect(!service.listening)
        #expect(mode(path) == nil)
    }

    @Test func replacesAStaleSocketButNotALiveOne() throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let path = dir + "/agent.sock"

        let first = AgentSocketServer(path: path, onConnection: { _ in })
        try first.start()
        let second = AgentSocketServer(path: path, onConnection: { _ in })
        #expect(throws: AgentSocketServer.StartError.inUse(path)) { try second.start() }
        #expect(mode(path) != nil)
        first.stop()
        #expect(mode(path) == nil)

        // A crashed run's file: bound, never unlinked, nobody listening.
        let stale = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            let bytes = Array(path.utf8)
            buf.copyBytes(from: bytes)
            buf[bytes.count] = 0
        }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(stale, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        close(stale)
        try #require(bound == 0)
        let third = AgentSocketServer(path: path, onConnection: { _ in })
        try third.start()
        #expect(AgentSocketServer.isPrivateSocket(path))
        third.stop()

        // Something that isn't a socket is left alone.
        FileManager.default.createFile(atPath: path, contents: Data("keep".utf8))
        let fourth = AgentSocketServer(path: path, onConnection: { _ in })
        #expect(throws: AgentSocketServer.StartError.notASocket(path)) { try fourth.start() }
        #expect(FileManager.default.contents(atPath: path) == Data("keep".utf8))
    }

    @Test func refusesTooLongAPath() {
        let path = "/tmp/" + String(repeating: "x", count: 120) + "/agent.sock"
        let server = AgentSocketServer(path: path, onConnection: { _ in })
        #expect(throws: AgentSocketServer.StartError.pathTooLong(path)) { try server.start() }
    }

    @Test func dropsALineOverTheLimit() async throws {
        var fds: [Int32] = [0, 0]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        let conn = AgentConnection(fd: fds[0], peerPID: 0)
        let peer = fds[1]
        defer { close(peer) }
        final class Count: @unchecked Sendable { var n = 0; let lock = NSLock() }
        let count = Count()
        await withCheckedContinuation { (closed: CheckedContinuation<Void, Never>) in
            conn.start(onLine: { _ in count.lock.withLock { count.n += 1 } }, onClose: { closed.resume() })
            Task.detached {
                let file = FileHandle(fileDescriptor: peer, closeOnDealloc: false)
                try? file.write(contentsOf: Data("ok\n".utf8))
                try? file.write(contentsOf: Data(repeating: 0x61, count: AgentConnection.maxLine + 2))
            }
        }
        #expect(count.lock.withLock { count.n } == 1)
    }
}
