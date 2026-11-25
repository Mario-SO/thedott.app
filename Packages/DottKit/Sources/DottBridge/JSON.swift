import DottMCP

// Just enough JSON for the bridge and the CLI, with no Foundation: an
// order-preserving value (so `dott guide` lists arguments in the order the
// app defines them), a compact writer, and `envelope`, which reads a
// message's top-level `id` and `method` without building the rest (replies
// can be megabytes).

/// A JSON value. Numbers keep the text they were written as.
public enum JSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(String)
    case string(String)
    case array([JSONValue])
    case object(JSONObject)
}

/// A JSON object, members in the order they were written.
public struct JSONObject: Equatable, Sendable {
    public struct Member: Equatable, Sendable {
        public var key: String
        public var value: JSONValue
    }

    public var members: [Member]

    public init(members: [Member] = []) {
        self.members = members
    }

    /// Members in this order; nil values are left out.
    public init(_ pairs: KeyValuePairs<String, JSONValue?>) {
        members = pairs.compactMap { key, value in value.map { Member(key: key, value: $0) } }
    }

    /// The value of `key` (the last one, if it repeats).
    public subscript(key: String) -> JSONValue? {
        members.last(where: { $0.key == key })?.value
    }

    public var isEmpty: Bool { members.isEmpty }
}

public struct JSONError: Error, Equatable, Sendable {
    /// Byte offset where the input stopped making sense.
    public let offset: Int
}

extension JSONValue {
    public var string: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var object: JSONObject? {
        if case .object(let o) = self { return o }
        return nil
    }

    public var array: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    /// True only for JSON `true`.
    public var isTrue: Bool { self == .bool(true) }

    public subscript(key: String) -> JSONValue? { object?[key] }

    /// Compact JSON text.
    public var json: String {
        var out = ""
        write(into: &out)
        return out
    }

    private func write(into out: inout String) {
        switch self {
        case .null: out += "null"
        case .bool(let b): out += b ? "true" : "false"
        case .number(let n): out += n
        case .string(let s): out += jsonQuoted(s)
        case .array(let items):
            out += "["
            for (k, item) in items.enumerated() {
                if k > 0 { out += "," }
                item.write(into: &out)
            }
            out += "]"
        case .object(let o):
            out += "{"
            for (k, m) in o.members.enumerated() {
                if k > 0 { out += "," }
                out += jsonQuoted(m.key)
                out += ":"
                m.value.write(into: &out)
            }
            out += "}"
        }
    }

    /// One complete JSON text (surrounding whitespace allowed).
    public static func parse(_ text: String) throws(JSONError) -> JSONValue {
        try parse(Array(text.utf8))
    }

    public static func parse(_ bytes: [UInt8]) throws(JSONError) -> JSONValue {
        let result: Result<JSONValue, JSONError> = bytes.withUnsafeBufferPointer { b in
            var s = JSONScanner(b)
            do throws(JSONError) {
                s.skipWhitespace()
                let v = try s.value(depth: 0)
                s.skipWhitespace()
                guard s.i == b.count else { throw s.error() }
                return .success(v)
            } catch {
                return .failure(error)
            }
        }
        return try result.get()
    }
}

/// `s` as a JSON string literal. Escapes what JSON requires (quote,
/// backslash, control characters) and nothing else, so `/` and non-ASCII
/// text stay as they are.
public func jsonQuoted(_ s: String) -> String {
    var out = "\""
    out.reserveCapacity(s.utf8.count + 2)
    for scalar in s.unicodeScalars {
        switch scalar {
        case "\"": out += "\\\""
        case "\\": out += "\\\\"
        case "\n": out += "\\n"
        case "\r": out += "\\r"
        case "\t": out += "\\t"
        case "\u{08}": out += "\\b"
        case "\u{0C}": out += "\\f"
        default:
            if scalar.value < 0x20 {
                let hex = String(scalar.value, radix: 16)
                out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
    }
    out += "\""
    return out
}

// MARK: - Request ids

/// A JSON-RPC id as the bridge keys it: strings re-quoted canonically (so
/// `"a\/b"` and `"a/b"` match), integers as written, other numbers as an
/// integer when they are one (`1.0` is `1`), anything else as compact JSON.
/// Both sides of the bridge go through this, so a reply's id finds its
/// request whichever JSON writer produced it.
func idKey(_ id: JSONValue) -> String {
    switch id {
    case .string(let s): return jsonQuoted(s)
    case .number(let n): return canonicalNumber(n)
    default: return id.json
    }
}

func canonicalNumber(_ raw: String) -> String {
    if raw.utf8.allSatisfy({ $0 == UInt8(ascii: "-") || ($0 >= 0x30 && $0 <= 0x39) }) { return raw }
    if let d = Double(raw), d.rounded() == d, abs(d) < 9_007_199_254_740_992 { return String(Int64(d)) }
    return raw
}

// MARK: - Envelopes

/// A JSON-RPC message's top-level `id` (keyed as `idKey` keys it), whether
/// it has a `method` (a request or notification, not a reply), and whether
/// that method is the app's `DottMCP.revokedMethod`.
struct Envelope: Equatable {
    var id: String?
    var hasMethod = false
    var revoked = false
}

/// Reads the envelope by skipping every other value, so nothing but the id
/// and method is copied, however big the result. A line that isn't a JSON
/// object (or breaks off) has none.
func envelope(_ line: [UInt8]) -> Envelope {
    line.withUnsafeBufferPointer { b in
        var s = JSONScanner(b)
        var env = Envelope()
        do {
            s.skipWhitespace()
            try s.expect(UInt8(ascii: "{"))
            s.skipWhitespace()
            if s.peek() == UInt8(ascii: "}") { return env }
            while true {
                s.skipWhitespace()
                let key = try s.string()
                s.skipWhitespace()
                try s.expect(UInt8(ascii: ":"))
                s.skipWhitespace()
                if key == "method", s.peek() == UInt8(ascii: "\"") {
                    env.hasMethod = true
                    env.revoked = try s.string() == DottMCP.revokedMethod
                } else if key == "method" {
                    env.hasMethod = true
                    try s.skipValue()
                } else if key == "id" {
                    env.id = nil
                    switch s.peek() ?? 0 {
                    case UInt8(ascii: "\""): env.id = jsonQuoted(try s.string())
                    case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"):
                        env.id = canonicalNumber(s.text(try s.number()))
                    case UInt8(ascii: "n"):
                        try s.literal("null")
                        env.id = "null"
                    default: try s.skipValue()
                    }
                } else {
                    try s.skipValue()
                }
                s.skipWhitespace()
                switch s.next() {
                case UInt8(ascii: ","): continue
                case UInt8(ascii: "}"): return env
                default: throw s.error()
                }
            }
        } catch {
            return Envelope()
        }
    }
}

// MARK: - Scanner

/// A cursor over JSON bytes. Strings and structure are validated as they
/// are read or skipped.
struct JSONScanner {
    let b: UnsafeBufferPointer<UInt8>
    var i = 0
    /// Deeper than this is a broken peer (and would risk the stack).
    static let maxDepth = 256

    init(_ b: UnsafeBufferPointer<UInt8>) {
        self.b = b
    }

    func error() -> JSONError { JSONError(offset: i) }

    func peek() -> UInt8? { i < b.count ? b[i] : nil }

    mutating func next() -> UInt8? {
        guard i < b.count else { return nil }
        defer { i += 1 }
        return b[i]
    }

    mutating func skipWhitespace() {
        while i < b.count {
            switch b[i] {
            case 0x20, 0x09, 0x0A, 0x0D: i += 1
            default: return
            }
        }
    }

    mutating func expect(_ c: UInt8) throws(JSONError) {
        guard peek() == c else { throw error() }
        i += 1
    }

    mutating func literal(_ word: StaticString) throws(JSONError) {
        let n = word.utf8CodeUnitCount
        guard b.count - i >= n else { throw error() }
        for k in 0..<n where b[i + k] != word.utf8Start[k] { throw error() }
        i += n
    }

    func text(_ r: Range<Int>) -> String {
        String(decoding: UnsafeBufferPointer(rebasing: b[r]), as: UTF8.self)
    }

    private func isDigit(_ c: UInt8?) -> Bool {
        guard let c else { return false }
        return c >= 0x30 && c <= 0x39
    }

    /// A number's text, checked against JSON's grammar.
    mutating func number() throws(JSONError) -> Range<Int> {
        let start = i
        if peek() == UInt8(ascii: "-") { i += 1 }
        guard isDigit(peek()) else { throw error() }
        if peek() == UInt8(ascii: "0") {
            i += 1
        } else {
            while isDigit(peek()) { i += 1 }
        }
        if peek() == UInt8(ascii: ".") {
            i += 1
            guard isDigit(peek()) else { throw error() }
            while isDigit(peek()) { i += 1 }
        }
        if peek() == UInt8(ascii: "e") || peek() == UInt8(ascii: "E") {
            i += 1
            if peek() == UInt8(ascii: "+") || peek() == UInt8(ascii: "-") { i += 1 }
            guard isDigit(peek()) else { throw error() }
            while isDigit(peek()) { i += 1 }
        }
        return start..<i
    }

    private mutating func hex4() throws(JSONError) -> UInt32 {
        guard b.count - i >= 4 else { throw error() }
        var v: UInt32 = 0
        for _ in 0..<4 {
            let c = b[i]
            let d: UInt32
            switch c {
            case 0x30...0x39: d = UInt32(c - 0x30)
            case 0x41...0x46: d = UInt32(c - 0x41 + 10)
            case 0x61...0x66: d = UInt32(c - 0x61 + 10)
            default: throw error()
            }
            v = v << 4 | d
            i += 1
        }
        return v
    }

    /// After a backslash: the escaped scalar.
    private mutating func escape() throws(JSONError) -> Unicode.Scalar {
        guard let e = next() else { throw error() }
        switch e {
        case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): return Unicode.Scalar(e)
        case UInt8(ascii: "b"): return "\u{08}"
        case UInt8(ascii: "f"): return "\u{0C}"
        case UInt8(ascii: "n"): return "\n"
        case UInt8(ascii: "r"): return "\r"
        case UInt8(ascii: "t"): return "\t"
        case UInt8(ascii: "u"):
            let u = try hex4()
            if (0xD800...0xDBFF).contains(u) {
                // A high surrogate needs its low half next.
                guard b.count - i >= 2, b[i] == UInt8(ascii: "\\"), b[i + 1] == UInt8(ascii: "u") else { throw error() }
                i += 2
                let low = try hex4()
                guard (0xDC00...0xDFFF).contains(low) else { throw error() }
                return Unicode.Scalar(0x10000 + ((u - 0xD800) << 10) + (low - 0xDC00))!
            }
            guard let scalar = Unicode.Scalar(u) else { throw error() }
            return scalar
        default:
            i -= 1
            throw error()
        }
    }

    /// A string, decoded.
    mutating func string() throws(JSONError) -> String {
        try expect(UInt8(ascii: "\""))
        let start = i
        // Most strings have no escapes: one pass, one copy.
        while i < b.count {
            let c = b[i]
            if c == UInt8(ascii: "\"") {
                defer { i += 1 }
                return text(start..<i)
            }
            if c == UInt8(ascii: "\\") { break }
            if c < 0x20 { throw error() }
            i += 1
        }
        var out = text(start..<i)
        while true {
            guard let c = peek() else { throw error() }
            if c == UInt8(ascii: "\"") {
                i += 1
                return out
            }
            if c < 0x20 { throw error() }
            if c == UInt8(ascii: "\\") {
                i += 1
                out.unicodeScalars.append(try escape())
                continue
            }
            // A run of plain bytes.
            let run = i
            while let p = peek(), p != UInt8(ascii: "\""), p != UInt8(ascii: "\\"), p >= 0x20 { i += 1 }
            out += text(run..<i)
        }
    }

    /// Steps over a string, checking its escapes, without copying it.
    mutating func skipString() throws(JSONError) {
        try expect(UInt8(ascii: "\""))
        while true {
            guard let c = next() else { throw error() }
            if c == UInt8(ascii: "\"") { return }
            if c < 0x20 {
                i -= 1
                throw error()
            }
            if c == UInt8(ascii: "\\") { _ = try escape() }
        }
    }

    /// Steps over one value of any depth, without recursion.
    mutating func skipValue() throws(JSONError) {
        var open: [UInt8] = []  // "{" or "[" per enclosing container
        while true {
            // A value.
            skipWhitespace()
            switch peek() ?? 0 {
            case UInt8(ascii: "{"):
                i += 1
                skipWhitespace()
                if peek() == UInt8(ascii: "}") {
                    i += 1
                } else {
                    open.append(UInt8(ascii: "{"))
                    try skipString()
                    skipWhitespace()
                    try expect(UInt8(ascii: ":"))
                    continue
                }
            case UInt8(ascii: "["):
                i += 1
                skipWhitespace()
                if peek() == UInt8(ascii: "]") {
                    i += 1
                } else {
                    open.append(UInt8(ascii: "["))
                    continue
                }
            case UInt8(ascii: "\""): try skipString()
            case UInt8(ascii: "t"): try literal("true")
            case UInt8(ascii: "f"): try literal("false")
            case UInt8(ascii: "n"): try literal("null")
            case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): _ = try number()
            default: throw error()
            }
            // After a value: close containers until one continues.
            while let top = open.last {
                skipWhitespace()
                let c = next()
                if c == UInt8(ascii: ",") {
                    if top == UInt8(ascii: "{") {
                        skipWhitespace()
                        try skipString()
                        skipWhitespace()
                        try expect(UInt8(ascii: ":"))
                    }
                    break
                }
                let close = top == UInt8(ascii: "{") ? UInt8(ascii: "}") : UInt8(ascii: "]")
                guard c == close else {
                    if c != nil { i -= 1 }
                    throw error()
                }
                open.removeLast()
            }
            if open.isEmpty { return }
        }
    }

    /// One value, built.
    mutating func value(depth: Int) throws(JSONError) -> JSONValue {
        guard depth < Self.maxDepth else { throw error() }
        switch peek() ?? 0 {
        case UInt8(ascii: "{"):
            i += 1
            var members: [JSONObject.Member] = []
            skipWhitespace()
            if peek() == UInt8(ascii: "}") {
                i += 1
                return .object(JSONObject(members: members))
            }
            while true {
                skipWhitespace()
                let key = try string()
                skipWhitespace()
                try expect(UInt8(ascii: ":"))
                skipWhitespace()
                members.append(.init(key: key, value: try value(depth: depth + 1)))
                skipWhitespace()
                switch next() {
                case UInt8(ascii: ","): continue
                case UInt8(ascii: "}"): return .object(JSONObject(members: members))
                default: throw error()
                }
            }
        case UInt8(ascii: "["):
            i += 1
            var items: [JSONValue] = []
            skipWhitespace()
            if peek() == UInt8(ascii: "]") {
                i += 1
                return .array(items)
            }
            while true {
                skipWhitespace()
                items.append(try value(depth: depth + 1))
                skipWhitespace()
                switch next() {
                case UInt8(ascii: ","): continue
                case UInt8(ascii: "]"): return .array(items)
                default: throw error()
                }
            }
        case UInt8(ascii: "\""): return .string(try string())
        case UInt8(ascii: "t"):
            try literal("true")
            return .bool(true)
        case UInt8(ascii: "f"):
            try literal("false")
            return .bool(false)
        case UInt8(ascii: "n"):
            try literal("null")
            return .null
        case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"):
            return .number(text(try number()))
        default:
            throw error()
        }
    }
}
