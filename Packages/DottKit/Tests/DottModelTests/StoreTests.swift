import Foundation
import SwiftData
import Testing
@testable import DottModel

@MainActor
struct StoreTests {
    @Test func seedAndQueryToday() throws {
        let container = try DottStore.makeContainer(.inMemory)
        let ctx = container.mainContext
        SampleData.seed(ctx)
        let today = try DottStore.todos(for: SampleData.referenceDay, in: ctx)
        #expect(today.count == 7)
        #expect(try DottStore.inbox(in: ctx).map(\.title) == ["Pack adapter (Type F)"])
        #expect(try DottStore.area(named: "lisbon", in: ctx)?.name == "Lisbon")
        let notes = try DottStore.notes(in: ctx)
        #expect(notes.first?.title == "Lisbon trip ideas") // pinned first
    }

    @Test func decorationsRoundTrip() {
        let note = Note(title: "x")
        note.decorations = [Decoration(kind: .washi, style: "dots", colorName: "amber", x: 0.8, y: 0, rotation: 4)]
        #expect(note.decorations.first?.style == "dots")
    }
}
