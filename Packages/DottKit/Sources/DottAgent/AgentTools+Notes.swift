import DottModel
import Foundation
import SwiftData
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// The note and list tools. Every note an agent creates or changes records
/// it in `lastAgent`.
extension AgentTools {
    // MARK: - Notes

    static func findNote(_ ctx: AgentToolContext) throws -> Note {
        let id = try uuid(ctx, kind: "note", hint: "list_notes")
        guard let note = try DottStore.note(id: id, in: ctx.context) else {
            throw AgentToolError("No note with id \(id.uuidString). It may have been deleted; call list_notes for current ids.", log: "no such note")
        }
        return note
    }

    static func noteSummary(_ n: Note, _ d: AgentDates) -> String {
        var parts = [n.title.isEmpty ? "(untitled)" : n.title]
        if let area = n.area { parts.append(area.name) }
        if n.pinned { parts.append("pinned") }
        parts.append(plural(n.body.count, "char"))
        parts.append("updated \(d.moment(n.updatedAt))")
        if let agent = n.lastAgent { parts.append("changed by \(agent)") }
        return parts.joined(separator: " · ")
    }

    static func listNotes(_ ctx: AgentToolContext) throws -> AgentToolResult {
        let d = ctx.dates
        var notes = try DottStore.notes(in: ctx.context)
        var filters: [String] = []
        if let list = ctx.string("list") {
            let area = try area(named: list, ctx)
            notes = notes.filter { $0.area?.id == area.id }
            filters.append("in \(area.name)")
        }
        if let query = ctx.string("query") {
            notes = notes.filter {
                $0.title.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                    || $0.body.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
            filters.append("matching the query")
        }
        let limit = try ctx.int("limit") ?? 50
        let shown = Array(notes.prefix(limit))
        var head = plural(notes.count, "note") + (filters.isEmpty ? "" : " " + filters.joined(separator: ", "))
        if shown.count < notes.count { head += " (showing \(shown.count); raise limit or filter for more)" }
        var lines = [head + (shown.isEmpty ? "." : ":")]
        for n in shown {
            lines.append("- \(noteSummary(n, d)) [id: \(n.id.uuidString)]")
            let first = preview(n.body)
            if !first.isEmpty { lines.append("  \(first)") }
        }
        return AgentToolResult(lines.joined(separator: "\n"), log: plural(notes.count, "note"))
    }

    static func readNote(_ ctx: AgentToolContext) throws -> AgentToolResult {
        let d = ctx.dates
        let n = try findNote(ctx)
        var meta = ["id: \(n.id.uuidString)", "list: \(n.area?.name ?? "none")"]
        if n.pinned { meta.append("pinned") }
        meta.append("created \(d.moment(n.createdAt))")
        meta.append("updated \(d.moment(n.updatedAt))")
        if let agent = n.lastAgent { meta.append("changed by \(agent)") }
        let text = "# \(n.title.isEmpty ? "(untitled)" : n.title)\n\(meta.joined(separator: " · "))\n\n\(n.body.isEmpty ? "(empty)" : n.body)"
        return AgentToolResult(text, log: "read note (\(n.body.count) chars) \(n.id.uuidString)")
    }

    static func createNote(_ ctx: AgentToolContext) throws -> AgentToolResult {
        let title = try ctx.require("title")
        let area = try ctx.string("list").map { try self.area(named: $0, ctx) }
        let note = Note(title: title, body: ctx.text("body") ?? "", area: area, pinned: ctx.bool("pinned") ?? false)
        note.lastAgent = ctx.client
        ctx.context.insert(note)
        try save(ctx)
        return AgentToolResult(
            "Created note [id: \(note.id.uuidString)]\n- \(noteSummary(note, ctx.dates))",
            log: "created note (\(note.body.count) chars) \(note.id.uuidString)"
        )
    }

    static func updateNote(_ ctx: AgentToolContext) throws -> AgentToolResult {
        let note = try findNote(ctx)
        // Checked first, so a bad argument changes nothing.
        var title: String?
        if ctx.has("title") {
            guard let t = ctx.string("title") else { throw AgentToolError("“title” can't be empty.") }
            title = t
        }
        let body = ctx.text("body")
        let append = ctx.text("append")
        if body != nil, append != nil {
            throw AgentToolError("Pass “body” (replaces the whole text) or “append” (adds to the end), not both.")
        }
        var area: Area??
        if let list = ctx.text("list") {
            let name = list.trimmingCharacters(in: .whitespaces)
            area = .some(name.isEmpty ? nil : try self.area(named: name, ctx))
        }
        let pinned = ctx.bool("pinned")

        var changed: [String] = []
        if let title, title != note.title { note.title = title; changed.append("title") }
        if let body, body != note.body { note.body = body; changed.append("body") }
        if let append, !append.isEmpty {
            let separator = note.body.isEmpty || note.body.hasSuffix("\n") ? "" : "\n"
            note.body += separator + append
            changed.append("appended \(append.count) chars")
        }
        if let area, area?.id != note.area?.id { note.area = area; changed.append("list") }
        if let pinned, pinned != note.pinned { note.pinned = pinned; changed.append(pinned ? "pinned" : "unpinned") }

        guard !changed.isEmpty else {
            return AgentToolResult("Nothing changed [id: \(note.id.uuidString)]\n- \(noteSummary(note, ctx.dates))", log: "no change \(note.id.uuidString)")
        }
        note.lastAgent = ctx.client
        note.updatedAt = Date()
        try save(ctx)
        let what = changed.joined(separator: ", ")
        return AgentToolResult(
            "Updated note (\(what)) [id: \(note.id.uuidString)]\n- \(noteSummary(note, ctx.dates))",
            log: "updated note: \(what) (\(note.body.count) chars) \(note.id.uuidString)"
        )
    }

    static func deleteNote(_ ctx: AgentToolContext) throws -> AgentToolResult {
        guard ctx.world.allowsDelete else { throw AgentToolError.deleteOff }
        let note = try findNote(ctx)
        let id = note.id.uuidString
        let title = note.title
        ctx.context.delete(note)
        try save(ctx)
        return AgentToolResult("Deleted note “\(title)” [id: \(id)].", log: "deleted note \(id)")
    }

    // MARK: - Lists

    static let colors = ["cobalt", "green", "violet", "amber", "red", "graphite"]

    static func listLists(_ ctx: AgentToolContext) throws -> AgentToolResult {
        let areas = try DottStore.areas(ctx.context)
        var lines = [areas.isEmpty ? "No lists yet." : "\(plural(areas.count, "list")):"]
        for a in areas {
            let open = (a.todos ?? []).filter { !$0.isDone }.count
            let notes = (a.notes ?? []).count
            lines.append("- \(a.name) · \(a.colorName) · \(a.symbol) · \(plural(open, "open todo")) · \(plural(notes, "note")) [id: \(a.id.uuidString)]")
        }
        let inbox = try DottStore.inbox(in: ctx.context).count
        lines.append("Inbox (todos with no day): \(plural(inbox, "open todo")).")
        return AgentToolResult(lines.joined(separator: "\n"), log: plural(areas.count, "list"))
    }

    static func createList(_ ctx: AgentToolContext) throws -> AgentToolResult {
        let name = try ctx.require("name")
        if let existing = try DottStore.area(named: name, in: ctx.context) {
            throw AgentToolError("There's already a list named “\(existing.name)” [id: \(existing.id.uuidString)].", log: "list exists")
        }
        let color = ctx.string("color") ?? "cobalt"
        let symbol = ctx.string("symbol") ?? "list.bullet"
        guard isSymbol(symbol) else {
            throw AgentToolError("“\(symbol)” isn't an SF Symbols name. Try “briefcase”, “house”, “cart”, “airplane” or leave it out.", log: "unknown symbol")
        }
        let order = (try DottStore.areas(ctx.context).map(\.order).max() ?? 0) + 1
        let area = Area(name: name, colorName: color, symbol: symbol, order: order)
        ctx.context.insert(area)
        try save(ctx)
        return AgentToolResult(
            "Created list “\(area.name)” · \(color) · \(symbol) [id: \(area.id.uuidString)]",
            log: "created list (\(name.count) chars) \(area.id.uuidString)"
        )
    }

    private static func isSymbol(_ name: String) -> Bool {
        #if canImport(AppKit)
        NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        #elseif canImport(UIKit)
        UIImage(systemName: name) != nil
        #else
        true
        #endif
    }
}
