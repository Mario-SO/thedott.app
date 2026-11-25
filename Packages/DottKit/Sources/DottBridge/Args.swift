/// Subcommand options, in the spirit of Ghostty's CLI arguments but small.
/// An option is `--name value`, `--name=value`, or a switch (`--name`);
/// `short` maps one-letter flags to options (`-f` for `file`). Positional
/// arguments fill `positional` in order, the last taking all the rest when
/// `variadic`. Positionals in `required` must be given. Anything that looks
/// like an option but isn't one is an error, never a positional; `--` ends
/// options.
public struct ArgSpec: Sendable {
    public enum Kind: Sendable { case flag, text, integer }

    public var positional: [String]
    public var variadic: Bool
    public var required: Set<String>
    public var options: [String: Kind]
    public var short: [String: String]

    public init(
        positional: [String] = [],
        variadic: Bool = false,
        required: Set<String> = [],
        options: [String: Kind] = [:],
        short: [String: String] = [:]
    ) {
        self.positional = positional
        self.variadic = variadic
        self.required = required
        self.options = options
        self.short = short
    }
}

public struct ArgsError: Error, Equatable, Sendable {
    public enum Kind: Sendable { case unknownOption, missingValue, invalidValue, unexpectedArgument, missingArgument }
    public var kind: Kind
    /// The argument as given (or the missing positional's name).
    public var arg: String
    /// The value that didn't convert.
    public var value: String = ""
}

public struct ParsedArgs: Equatable, Sendable {
    public enum Value: Equatable, Sendable {
        case flag
        case text(String)
        case integer(Int64)
        case texts([String])
    }

    public var values: [String: Value] = [:]

    public func flag(_ name: String) -> Bool { values[name] == .flag }

    /// A text option, or a positional (a variadic one joined by spaces).
    public func text(_ name: String) -> String? {
        switch values[name] {
        case .text(let s): s
        case .texts(let list): list.joined(separator: " ")
        default: nil
        }
    }

    public func integer(_ name: String) -> Int64? {
        if case .integer(let n) = values[name] { return n }
        return nil
    }

    public func texts(_ name: String) -> [String] {
        switch values[name] {
        case .texts(let list): list
        case .text(let s): [s]
        default: []
        }
    }
}

extension ArgSpec {
    public func parse(_ argv: [String]) throws(ArgsError) -> ParsedArgs {
        var result = ParsedArgs()
        var nextPositional = 0
        var optionsDone = false
        var i = 0
        while i < argv.count {
            let arg = argv[i]
            defer { i += 1 }
            if !optionsDone && arg == "--" {
                optionsDone = true
                continue
            }
            if !optionsDone && arg.count > 1 && arg.hasPrefix("-") {
                var value: String?
                let name: String
                if arg.hasPrefix("--") {
                    let body = arg.dropFirst(2)
                    if let eq = body.firstIndex(of: "=") {
                        value = String(body[body.index(after: eq)...])
                        name = String(body[..<eq])
                    } else {
                        name = String(body)
                    }
                } else {
                    guard let long = short[String(arg.dropFirst())] else { throw ArgsError(kind: .unknownOption, arg: arg) }
                    name = long
                }
                guard let kind = options[name] else { throw ArgsError(kind: .unknownOption, arg: arg) }
                switch kind {
                case .flag:
                    if value != nil { throw ArgsError(kind: .unexpectedArgument, arg: arg) }
                    result.values[name] = .flag
                case .text, .integer:
                    let v: String
                    if let value {
                        v = value
                    } else {
                        i += 1
                        guard i < argv.count else { throw ArgsError(kind: .missingValue, arg: arg) }
                        v = argv[i]
                    }
                    if kind == .text {
                        result.values[name] = .text(v)
                    } else {
                        guard let n = Int64(v) else { throw ArgsError(kind: .invalidValue, arg: arg, value: v) }
                        result.values[name] = .integer(n)
                    }
                }
                continue
            }
            if nextPositional < positional.count {
                let name = positional[nextPositional]
                nextPositional += 1
                result.values[name] = variadic && nextPositional == positional.count ? .texts([arg]) : .text(arg)
            } else if variadic, let last = positional.last, case .texts(let list) = result.values[last] {
                result.values[last] = .texts(list + [arg])
            } else {
                throw ArgsError(kind: .unexpectedArgument, arg: arg)
            }
        }
        for name in positional where required.contains(name) && result.values[name] == nil {
            throw ArgsError(kind: .missingArgument, arg: name)
        }
        return result
    }
}
