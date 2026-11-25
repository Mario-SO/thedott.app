import Darwin
import Foundation
import Testing
@testable import DottBridge

/// How long a test waits for a line before failing instead of hanging.
let lineTimeout: Int32 = 5000

struct TestFailure: Error, CustomStringConvertible {
    var description: String
}

/// A connected pair of stream sockets. SIGPIPE is off, so a closed peer is
/// a write error.
func pair() throws -> (Int32, Int32) {
    ignoreSIGPIPE()
    var fds: [Int32] = [-1, -1]
    guard socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0 else { throw TestFailure(description: "socketpair") }
    var one: Int32 = 1
    for fd in fds { setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)) }
    return (fds[0], fds[1])
}

/// A short, unique socket path under /tmp (sun_path holds 104 bytes).
func tempSocketPath(_ tag: String) -> String {
    let path = "/tmp/dott-\(tag)-\(getpid())-\(UInt32.random(in: 0...UInt32.max)).sock"
    unlink(path)
    return path
}

/// A fake app: a listening Unix socket at `path`.
func listen(_ path: String) throws -> Int32 {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes) }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw TestFailure(description: "socket") }
    unlink(path)
    let rc = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard rc == 0, Darwin.listen(fd, 4) == 0 else {
        close(fd)
        throw TestFailure(description: "bind/listen \(path)")
    }
    return fd
}

/// The next connection to `server`, waiting at most `lineTimeout`.
func acceptOne(_ server: Int32) throws -> Int32 {
    guard waitFor(server, Int16(POLLIN), timeout: lineTimeout) else { throw TestFailure(description: "no connection") }
    let fd = accept(server, nil, nil)
    guard fd >= 0 else { throw TestFailure(description: "accept") }
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    return fd
}

/// Whether a connection is waiting on `server` right now.
func pendingConnection(_ server: Int32) -> Bool {
    waitFor(server, Int16(POLLIN), timeout: 0)
}

func send(_ fd: Int32, _ line: String) throws {
    try writeLine(fd, line)
}

/// The next line from `r`, as text.
@discardableResult
func readText(_ r: LineReader) throws -> String {
    guard let line = try r.readLine(timeout: lineTimeout) else { throw TestFailure(description: "unexpected EOF") }
    return String(decoding: line, as: UTF8.self)
}

/// The next line from `r` contains `needle`.
@discardableResult
func expectLine(_ r: LineReader, _ needle: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> String {
    let line = try readText(r)
    #expect(line.contains(needle), "expected a line containing \(needle), got \(line)", sourceLocation: sourceLocation)
    return line
}

/// Nothing more is waiting on `fd`.
func expectQuiet(_ fd: Int32, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(!waitFor(fd, Int16(POLLIN), timeout: 0), "unexpected bytes waiting", sourceLocation: sourceLocation)
}

extension Bridge {
    func fromClient(_ line: String) { fromClient(Array(line.utf8)) }
}

/// Runs `body` on its own thread; `wait` returns its result.
final class Background<T: Sendable>: @unchecked Sendable {
    private let done = DispatchSemaphore(value: 0)
    private var value: T?

    init(_ body: @escaping @Sendable () -> T) {
        let thread = Thread { [self] in
            value = body()
            done.signal()
        }
        thread.start()
    }

    func wait(seconds: Int = 5) throws -> T {
        guard done.wait(timeout: .now() + .seconds(seconds)) == .success, let value else {
            throw TestFailure(description: "background work didn't finish")
        }
        return value
    }
}
