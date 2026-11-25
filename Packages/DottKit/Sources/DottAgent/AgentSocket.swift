#if os(macOS)
import Darwin
import DottMCP
import Foundation

/// The agent socket: a Unix domain stream socket carrying newline-delimited
/// JSON-RPC 2.0, one message per line (MCP's stdio framing, so `dott mcp`
/// can relay it byte for byte).
///
/// Plain BSD sockets, off the main thread. Accepting runs on a dispatch
/// source; each connection gets a reader thread (blocking reads) and
/// non-blocking writes with a bounded backlog (`AgentConnection`), so a
/// slow or stuck peer never blocks the UI, a disconnect, or turning
/// agents off. Lines are handed on as raw `Data`; parsing happens on the
/// main actor.
///
/// Sendable by confinement: `path` and the callbacks are immutable, and
/// the listener state (`listenFD`, `source`) is only touched on `queue`,
/// where `start`, `stop` and the accept handler all run.
final class AgentSocketServer: @unchecked Sendable {
    enum StartError: LocalizedError, Equatable {
        case pathTooLong(String)
        case inUse(String)
        case notASocket(String)
        case system(String, Int32)

        var errorDescription: String? {
            switch self {
            case .pathTooLong(let p): "Socket path is too long: \(p)"
            case .inUse(let p): "Another copy of Dott is already listening at \(p)"
            case .notASocket(let p): "\(p) exists and isn't a socket; not touching it"
            case .system(let what, let err): "\(what) failed: \(String(cString: strerror(err)))"
            }
        }
    }

    let path: String
    /// Called on the accept queue for each peer that passed the uid check.
    private let onConnection: @Sendable (AgentConnection) -> Void
    /// Called on the accept queue when a peer is turned away (another uid).
    private let onRejected: @Sendable (uid_t) -> Void

    private let queue = DispatchQueue(label: "app.thedott.agent.accept")
    private var listenFD: Int32 = -1 // queue only
    private var source: DispatchSourceRead? // queue only

    init(
        path: String,
        onConnection: @escaping @Sendable (AgentConnection) -> Void,
        onRejected: @escaping @Sendable (uid_t) -> Void = { _ in }
    ) {
        self.path = path
        self.onConnection = onConnection
        self.onRejected = onRejected
    }

    /// Binds and listens. A stale file from a crashed run is replaced; a
    /// live one (another instance) is left alone.
    ///
    /// Only this user can connect: the socket is made 0600 after `bind` and
    /// before `listen`, and nobody can connect to a socket that isn't
    /// listening yet, so there's no window where its mode is wider. (No
    /// `umask`: that's process-wide, and would race other threads creating
    /// files.) The caller puts it in a 0700 directory, and every peer's uid
    /// is checked as well.
    func start() throws {
        try queue.sync { try startOnQueue() }
    }

    private func startOnQueue() throws {
        guard listenFD < 0 else { return }
        var addr = sockaddr_un()
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { throw StartError.pathTooLong(path) }
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            buf.copyBytes(from: bytes)
            buf[bytes.count] = 0
        }

        try removeStale(&addr)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw StartError.system("socket", errno) }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0 else {
            let err = errno
            close(fd)
            throw StartError.system("bind", err)
        }
        // Not following a link: if the path was swapped under us, fail
        // rather than change some other file's mode.
        guard fchmodat(AT_FDCWD, path, 0o600, AT_SYMLINK_NOFOLLOW) == 0, Self.isPrivateSocket(path) else {
            let err = errno
            close(fd)
            unlink(path)
            throw StartError.system("chmod", err == 0 ? EPERM : err)
        }
        guard listen(fd, 8) == 0 else {
            let err = errno
            close(fd)
            unlink(path)
            throw StartError.system("listen", err)
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        listenFD = fd

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptPending() }
        source.setCancelHandler { close(fd) }
        self.source = source
        source.resume()
    }

    /// A socket owned by us that only we can open.
    static func isPrivateSocket(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFSOCK
            && st.st_uid == getuid() && (st.st_mode & 0o077) == 0
    }

    /// Stops accepting and removes the socket file. Open connections are
    /// closed by their owner.
    func stop() {
        queue.sync {
            source?.cancel()
            source = nil
            if listenFD >= 0 { unlink(path) }
            listenFD = -1
        }
    }

    private func removeStale(_ addr: inout sockaddr_un) throws {
        var st = stat()
        guard lstat(path, &st) == 0 else { return } // nothing there
        guard (st.st_mode & S_IFMT) == S_IFSOCK else { throw StartError.notASocket(path) }
        // Someone answering means it isn't stale.
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        if probe >= 0 {
            defer { close(probe) }
            let live = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(probe, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            if live == 0 { throw StartError.inUse(path) }
        }
        unlink(path)
    }

    private func acceptPending() {
        dispatchPrecondition(condition: .onQueue(queue))
        while listenFD >= 0 {
            let fd = accept(listenFD, nil, nil)
            if fd < 0 { return } // EAGAIN: drained
            // Peer credentials: the kernel's word on who connected. The
            // socket's 0600 mode already keeps other users out; this also
            // covers a file whose mode was changed under us.
            var uid: uid_t = 0, gid: gid_t = 0
            guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else {
                onRejected(uid)
                close(fd)
                continue
            }
            // Accepted sockets inherit O_NONBLOCK, and keep it: writes must
            // never block (on Unix sockets, MSG_DONTWAIT alone still does);
            // the reader waits in poll instead.
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            var one: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            var pid: pid_t = 0
            var len = socklen_t(MemoryLayout<pid_t>.size)
            getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &len)
            onConnection(AgentConnection(fd: fd, peerPID: pid))
        }
    }
}

/// One peer, on a non-blocking socket. Lines in on a reader thread, which
/// waits in `poll`; lines out without ever blocking: each reply is queued
/// and written as far as the socket takes it, and a write source on
/// `writes` sends the rest as the peer reads. A peer that stops reading can
/// hold at most `maxQueuedBytes` of replies; past that it's disconnected.
///
/// The fd is closed exactly once, by whichever finishes last of the reader
/// and any write source (`closeIfDoneLocked`), so no read, write or
/// shutdown can land on a reused descriptor. Disconnecting is a `shutdown`
/// under the lock, which never waits on the peer: the reader then sees EOF
/// and finishes.
///
/// Sendable by locking: the mutable state below is only touched with
/// `lock` held; the callbacks belong to the reader thread.
final class AgentConnection: @unchecked Sendable {
    let id = UUID()
    let peerPID: pid_t
    /// The peer's executable name, for the activity log ("dott").
    let peerName: String

    /// Requests above this are a broken peer, not a message.
    static let maxLine = DottMCP.maxRequestLine
    /// Unread replies a peer may leave queued.
    static let maxQueuedBytes = DottMCP.maxQueuedReplyBytes

    private let fd: Int32
    private let writes = DispatchQueue(label: "app.thedott.agent.write")
    private let lock = NSLock()
    // Guarded by `lock`:
    /// No more writes: shut down, or about to close. Set once.
    private var closing = false
    /// The reader has stopped (or never ran); it no longer touches the fd.
    private var readerDone = false
    private var fdClosed = false
    /// Replies not yet written; `outbox[..<sent]` is already on the wire.
    private var outbox = Data()
    private var sent = 0
    /// Armed while the socket is full. `writerGeneration` tells the live
    /// source's events from a cancelled one's.
    private var writer: DispatchSourceWrite?
    private var writerGeneration = 0
    /// Write sources whose cancel handler hasn't run: the fd stays open for them.
    private var sources = 0

    /// The peer process, told apart from a later one that reuses its pid:
    /// what Disconnect refuses (`AgentService.disconnect`). Nil if the
    /// process couldn't be looked up.
    let peer: AgentPeer?

    init(fd: Int32, peerPID: pid_t) {
        self.fd = fd
        self.peerPID = peerPID
        var buf = [UInt8](repeating: 0, count: 256)
        let found = peerPID > 0 && proc_name(peerPID, &buf, UInt32(buf.count)) > 0
        peerName = found ? String(decoding: buf.prefix { $0 != 0 }, as: UTF8.self) : "unknown"
        peer = AgentPeer(pid: peerPID)
    }

    /// Starts the reader. `onLine` gets each line, in order, on the reader
    /// thread; `onClose` follows the last one, once.
    func start(onLine: @escaping @Sendable (Data) -> Void, onClose: @escaping @Sendable () -> Void) {
        let thread = Thread { [self] in readLoop(onLine: onLine, onClose: onClose) }
        thread.name = "app.thedott.agent.read"
        thread.start()
    }

    /// Queues one message (a newline is appended) and writes what the
    /// socket takes now. Never blocks.
    func send(_ message: Data) {
        lock.withLock {
            guard !closing else { return }
            guard outbox.count - sent + message.count + 1 <= Self.maxQueuedBytes else {
                return shutDownLocked() // a peer that stopped reading
            }
            outbox.append(message)
            outbox.append(0x0A)
            if writer == nil { flushLocked() } // else the source writes when there's room
        }
    }

    /// Turns away a connection that was never started: with no reader to
    /// see EOF and close it, the fd is closed here.
    func refuse() {
        lock.withLock {
            shutDownLocked()
            readerDone = true
            closeIfDoneLocked()
        }
    }

    /// Disconnects at once, dropping unsent replies; `onClose` follows
    /// from the reader.
    func disconnect() {
        lock.withLock { shutDownLocked() }
    }

    // MARK: - Writing (lock held)

    private func flushLocked() {
        while !closing, sent < outbox.count {
            let n = outbox.withUnsafeBytes { buf in
                Darwin.send(fd, buf.baseAddress! + sent, buf.count - sent, 0)
            }
            if n > 0 {
                sent += n
                continue
            }
            if n < 0, errno == EINTR { continue }
            if n < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                // Drop what's written once it's most of the buffer, so a
                // big reply isn't copied again on every wakeup.
                if sent >= 1 << 20, sent * 2 >= outbox.count {
                    outbox = Data(outbox[(outbox.startIndex + sent)...])
                    sent = 0
                }
                return armLocked()
            }
            return shutDownLocked() // the peer is gone; the reader sees EOF and cleans up
        }
        outbox = Data()
        sent = 0
        disarmLocked()
    }

    private func armLocked() {
        guard writer == nil else { return }
        writerGeneration += 1
        let generation = writerGeneration
        let source = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: writes)
        sources += 1
        source.setEventHandler { [self] in
            lock.withLock {
                guard writer != nil, writerGeneration == generation else { return }
                flushLocked()
            }
        }
        // Holds the connection until the fd may close.
        source.setCancelHandler { [self] in
            lock.withLock {
                sources -= 1
                closeIfDoneLocked()
            }
        }
        writer = source
        source.resume()
    }

    private func disarmLocked() {
        guard let writer else { return }
        self.writer = nil
        writer.cancel()
    }

    /// Stops all writing and wakes the reader with EOF. Doesn't close the fd.
    private func shutDownLocked() {
        guard !closing else { return }
        closing = true
        outbox = Data()
        sent = 0
        disarmLocked()
        if !fdClosed { shutdown(fd, SHUT_RDWR) }
    }

    private func closeIfDoneLocked() {
        guard readerDone, sources == 0, !fdClosed else { return }
        fdClosed = true
        close(fd)
    }

    // MARK: - Reading

    private func readLoop(onLine: (Data) -> Void, onClose: @escaping @Sendable () -> Void) {
        var pending = Data()
        var head = 0
        var scanned = 0
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        reading: while true {
            let n = read(fd, &chunk, chunk.count)
            if n < 0, errno == EINTR { continue }
            if n < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                // Nothing yet: wait for data, EOF or a shutdown.
                var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                _ = poll(&p, 1, -1)
                continue
            }
            if n <= 0 { break }
            pending.append(chunk, count: n)
            while let newline = pending[scanned...].firstIndex(of: 0x0A) {
                guard newline - head <= Self.maxLine else { break reading }
                var line = pending[head..<newline]
                if line.last == 0x0D { line = line.dropLast() }
                if !line.isEmpty { onLine(Data(line)) }
                head = newline + 1
                scanned = head
            }
            scanned = pending.count
            if pending.count - head > Self.maxLine { break reading }
            if head > 0 {
                pending = Data(pending[head...])
                scanned -= head
                head = 0
            }
        }
        lock.withLock {
            shutDownLocked()
            readerDone = true
            closeIfDoneLocked()
        }
        onClose()
    }
}

/// One process at the other end of the socket: its pid and when it
/// started, so a pid the system hands to a new process later is another
/// peer. (`dott mcp` is one process per agent session, so this is that
/// session.)
struct AgentPeer: Hashable, Sendable {
    let pid: pid_t
    /// Microseconds since 1970, from the kernel's process table.
    let started: UInt64

    init(pid: pid_t, started: UInt64) {
        self.pid = pid
        self.started = started
    }

    /// The running process `pid`, or nil if there's none (or it can't be read).
    init?(pid: pid_t) {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        self.init(pid: pid, started: UInt64(info.pbi_start_tvsec) * 1_000_000 + UInt64(info.pbi_start_tvusec))
    }
}
#endif
