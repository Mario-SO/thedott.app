import CoreFoundation
import Foundation

/// Checks a tool call's arguments against the tool's input schema (from
/// Resources/tools.json), once, before the tool runs: the schema is the
/// contract, so what it promises (types, enums, ranges, required keys, no
/// other keys) holds for every implementation.
///
/// Covers the subset of JSON Schema the definitions use: `type` (string,
/// boolean, integer, number, array with `items`), `enum`, `minimum`/`maximum`,
/// `required` and `additionalProperties: false`. A JSON `null` counts as
/// leaving the argument out; some clients send one for every optional field.
/// A number outside `minimum`/`maximum` is clamped into range, not refused,
/// so `limit: 10000` still lists (at the maximum).
///
/// A failure is a tool error (`isError`), not a JSON-RPC one, so the agent
/// reads why and can retry.
enum AgentArguments {
    static func validate(_ args: [String: Any], for tool: AgentToolSchema.Tool) throws -> [String: Any] {
        let properties = tool.properties
        let closed = tool.inputSchema["additionalProperties"] as? Bool == false
        var out: [String: Any] = [:]
        for key in args.keys.sorted() {
            guard let value = args[key], !(value is NSNull) else { continue }
            guard let property = properties[key] as? [String: Any] else {
                if closed {
                    let known = properties.keys.sorted().map { "“\($0)”" }
                    throw AgentToolError("\(tool.name) has no argument “\(key)”. "
                        + (known.isEmpty ? "It takes none." : "It takes \(known.joined(separator: ", "))."))
                }
                out[key] = value
                continue
            }
            out[key] = try check(value, key, property)
        }
        for key in tool.required where out[key] == nil {
            throw AgentToolError("Missing required argument “\(key)”.")
        }
        return out
    }

    /// The value to pass on: `value`, or a number clamped into its range.
    private static func check(_ value: Any, _ key: String, _ property: [String: Any]) throws -> Any {
        var result = value
        switch property["type"] as? String {
        case "string":
            guard value is String else { throw AgentToolError("“\(key)” must be a string.") }
        case "boolean":
            guard isBool(value) else { throw AgentToolError("“\(key)” must be true or false.") }
        case "integer":
            guard let n = number(value), Int(exactly: n) != nil else {
                throw AgentToolError("“\(key)” must be an integer.")
            }
            let clamped = clamp(n, property)
            if clamped != n { result = NSNumber(value: Int(clamped)) }
        case "number":
            guard let n = number(value), n.isFinite else { throw AgentToolError("“\(key)” must be a number.") }
            let clamped = clamp(n, property)
            if clamped != n { result = NSNumber(value: clamped) }
        case "array":
            guard let items = value as? [Any] else { throw AgentToolError("“\(key)” must be an array.") }
            if let item = property["items"] as? [String: Any] {
                result = try items.enumerated().map { i, v in try check(v, "\(key)[\(i)]", item) }
            }
        default:
            break
        }
        if let options = property["enum"] as? [Any],
           !options.contains(where: { ($0 as AnyObject).isEqual(value) }) {
            let list = options.map { "“\($0)”" }.joined(separator: ", ")
            throw AgentToolError("“\(key)” must be one of \(list).")
        }
        return result
    }

    private static func clamp(_ n: Double, _ property: [String: Any]) -> Double {
        var n = n
        if let min = (property["minimum"] as? NSNumber)?.doubleValue { n = Swift.max(n, min) }
        if let max = (property["maximum"] as? NSNumber)?.doubleValue { n = Swift.min(n, max) }
        return n
    }

    /// JSON true/false (JSONSerialization's CFBoolean), never 0 or 1.
    static func isBool(_ value: Any) -> Bool {
        guard let n = value as? NSNumber else { return false }
        return CFGetTypeID(n) == CFBooleanGetTypeID()
    }

    /// A JSON number that isn't a boolean.
    private static func number(_ value: Any) -> Double? {
        guard let n = value as? NSNumber, !isBool(n), !(value is String) else { return nil }
        return n.doubleValue
    }
}

/// The tool definitions, from Resources/tools.json: served verbatim on
/// `tools/list`, and the schema every call is checked against.
enum AgentToolSchema {
    /// One MCP tool definition. Immutable JSON, hence `@unchecked`.
    struct Tool: @unchecked Sendable {
        /// The `tools/list` entry, exactly as tools.json has it.
        let definition: [String: Any]

        var name: String { definition["name"] as? String ?? "" }
        var title: String { definition["title"] as? String ?? "" }
        var description: String { definition["description"] as? String ?? "" }
        var inputSchema: [String: Any] { definition["inputSchema"] as? [String: Any] ?? [:] }
        /// The input schema's properties, by argument name.
        var properties: [String: Any] { inputSchema["properties"] as? [String: Any] ?? [:] }
        var required: [String] { inputSchema["required"] as? [String] ?? [] }
    }

    static let tools: [Tool] = {
        guard let url = Bundle.module.url(forResource: "tools", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["tools"] as? [[String: Any]]
        else { preconditionFailure("DottAgent's tools.json is missing or isn't valid JSON") }
        return list.map(Tool.init(definition:))
    }()

    static func tool(_ name: String) -> Tool? { tools.first { $0.name == name } }
}
