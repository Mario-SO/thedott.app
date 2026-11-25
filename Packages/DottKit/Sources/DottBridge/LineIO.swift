import Darwin
import DottMCP

// The pieces of `dott` that talk to the app: connecting to its agent
// socket, and newline-delimited reads and writes on raw fds.
//
// This is plain Darwin on purpose. The app's socket is a local Unix stream
// carrying one JSON-RPC 2.0 message per line (the same framing as MCP's
// stdio transport), so `dott mcp` can relay traffic byte for byte.

public enum IOError: Error, Equatable, Sendable {
    case readFailed(Int32)
    case writeFailed(Int32)
    /// A line passed `LineReader.maxLine`: a broken peer, not a message.
    case lineTooLong
    case timedOut
}

/// A vanished peer is then a write error rather than a dead process.
public func ignoreSIGPIPE() {
    signal(SIGPIPE, SIG_IGN)
}

/// A connected stream socket to `path`, or nil when nothing listens there
/// (or the path can't be a socket's). SIGPIPE is off for it.
public func connectUnix(_ path: String) -> Int32? {
    let bytes = Array(path.utf8)
    var addr = sockaddr_un()
    let capacity = MemoryLayout.size(ofValue: addr.sun_path)
    guard !bytes.isEmpty, bytes.count < capacity, !bytes.contains(0) else { return nil }
    addr.sun_family = sa_family_t(AF_UNIX)
    addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes) }

    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    var one: Int32 = 1
    _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    let rc = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard rc == 0 else {
        close(fd)
        return nil
    }
    return fd
}

/// Waits until `fd` is ready for `events`, or `timeout` ms pass (-1: no
/// limit). False on timeout.
@discardableResult
func waitFor(_ fd: Int32, _ events: Int16, timeout: Int32 = -1) -> Bool {
    var p = pollfd(fd: fd, events: events, revents: 0)
    while true {
        let rc = poll(&p, 1, timeout)
        if rc < 0 && errno == EINTR { continue }
        return rc != 0
    }
}

/// All of `bytes`, through short writes, EINTR and a non-blocking fd.
public func writeAll(_ fd: Int32, _ bytes: [UInt8]) throws(IOError) {
    let failure: Int32? = bytes.withUnsafeBytes { raw in
        guard let base = raw.baseAddress else { return nil }
        var offset = 0
        while offset < raw.count {
            let n = write(fd, base + offset, raw.count - offset)
            if n < 0 {
                let e = errno
                if e == EINTR { continue }
                if e == EAGAIN {
                    waitFor(fd, Int16(POLLOUT))
                    continue
                }
                return e
            }
            offset += n
        }
        return nil
    }
    if let failure { throw .writeFailed(failure) }
}

/// One message plus its newline, in one write.
public func writeLine(_ fd: Int32, _ line: [UInt8]) throws(IOError) {
    var bytes = line
    bytes.append(0x0A)
    try writeAll(fd, bytes)
}

public func writeLine(_ fd: Int32, _ line: String) throws(IOError) {
    try writeLine(fd, Array(line.utf8))
}

/// Buffers bytes from an fd and hands out complete lines. `fill` does one
/// read (for poll loops); `readLine` waits for a line or EOF.
public final class LineReader {
    public let fd: Int32
    public let maxLine: Int
    private var buf: [UInt8] = []
    /// Start of unconsumed bytes in `buf`.
    private var head = 0
    /// Bytes this far past `head` are known to hold no newline.
    private var scanned = 0
    public private(set) var eof = false
    private var chunk = [UInt8](repeating: 0, count: 64 * 1024)

    public init(fd: Int32, maxLine: Int = DottMCP.maxReplyLine) {
        self.fd = fd
        self.maxLine = maxLine
    }

    /// The next complete line, without its newline (or "\r\n").
    public func next() -> [UInt8]? {
        let count = buf.count
        let from = head + scanned
        let newline: Int? = from < count ? buf.withUnsafeBufferPointer { p in
            guard let base = p.baseAddress, let hit = memchr(base + from, 0x0A, count - from) else { return nil }
            return base.distance(to: hit.assumingMemoryBound(to: UInt8.self))
        } : nil
        guard let newline else {
            scanned = count - head
            return nil
        }
        var end = newline
        if end > head && buf[end - 1] == 0x0D { end -= 1 }
        let line = Array(buf[head..<end])
        head = newline + 1
        scanned = 0
        return line
    }

    /// One read(2). False at EOF.
    public func fill() throws(IOError) -> Bool {
        if eof { return false }
        // Compact once everything before `head` has been handed out.
        if head > 0 {
            buf.removeSubrange(0..<head)
            head = 0
        }
        if buf.count > maxLine { throw .lineTooLong }
        while true {
            let n = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n < 0 {
                let e = errno
                if e == EINTR { continue }
                if e == EAGAIN {
                    waitFor(fd, Int16(POLLIN))
                    continue
                }
                throw .readFailed(e)
            }
            if n == 0 {
                eof = true
                return false
            }
            buf.append(contentsOf: chunk[0..<n])
            return true
        }
    }

    /// The next line; nil at EOF. With a `timeout` (ms), waiting longer than
    /// that for more bytes throws `timedOut`.
    public func readLine(timeout: Int32 = -1) throws(IOError) -> [UInt8]? {
        while true {
            if let line = next() { return line }
            if timeout >= 0 && !eof && !waitFor(fd, Int16(POLLIN), timeout: timeout) { throw .timedOut }
            if try !fill() { return nil }
        }
    }
}
