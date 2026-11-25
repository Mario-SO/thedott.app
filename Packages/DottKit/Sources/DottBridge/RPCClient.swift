import Darwin
import DottMCP

enum ClientError: Error, Equatable {
    case connectionClosed
    case io(IOError)
}

/// A JSON-RPC client over one connection, for the human subcommands.
final class RPCClient {
    let reader: LineReader
    private var nextID: Int64 = 1

    init(fd: Int32) {
        reader = LineReader(fd: fd)
    }

    func close() {
        Darwin.close(reader.fd)
    }

    /// Sends `method` with `params` (JSON text) and waits for the reply with
    /// the same id, skipping notifications and anything else. Only the
    /// matching reply is parsed in full.
    func request(_ method: String, params: String) throws(ClientError) -> JSONValue {
        let id = nextID
        nextID += 1
        let key = String(id)
        do {
            try writeLine(reader.fd, #"{"jsonrpc":"2.0","id":\#(id),"method":\#(jsonQuoted(method)),"params":\#(params)}"#)
            while let line = try reader.readLine() {
                let env = envelope(line)
                guard !env.hasMethod, env.id == key, let reply = try? JSONValue.parse(line) else { continue }
                return reply
            }
        } catch {
            throw .io(error)
        }
        throw .connectionClosed
    }

    func notify(_ method: String) throws(ClientError) {
        do {
            try writeLine(reader.fd, #"{"jsonrpc":"2.0","method":\#(jsonQuoted(method))}"#)
        } catch {
            throw .io(error)
        }
    }
}
