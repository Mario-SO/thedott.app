import Foundation
import SwiftData

/// Builds the model container and holds the queries screens and agents share.
public enum DottStore {
    /// The iCloud container. Must exist in the Apple Developer portal and be in
    /// the app's entitlements (App/*/Dott.Cloud.entitlements).
    public static let cloudContainer = "iCloud.app.thedott"

    public enum Storage: Sendable {
        case inMemory
        case local
        case cloud
    }

    /// Whether this build was signed with the iCloud entitlements. Set by the
    /// `DOTT_CLOUDKIT` build setting through Info.plist's `DottCloudKit` key.
    public static var cloudKitEnabledInBuild: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "DottCloudKit") as? String) == "YES"
    }

    /// Opens the store. With `.cloud` it syncs through the user's private
    /// CloudKit database; if that fails (no iCloud account, container not
    /// provisioned) it falls back to a local store so the app still opens.
    @MainActor
    public static func makeContainer(_ storage: Storage) throws -> ModelContainer {
        let schema = Schema(DottSchema.models)
        switch storage {
        case .inMemory:
            return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        case .local:
            return try ModelContainer(for: schema, configurations: ModelConfiguration("Dott", schema: schema, cloudKitDatabase: .none))
        case .cloud:
            do {
                return try ModelContainer(for: schema, configurations: ModelConfiguration("Dott", schema: schema, cloudKitDatabase: .private(cloudContainer)))
            } catch {
                print("Dott: iCloud store unavailable (\(error)); using a local store")
                return try makeContainer(.local)
            }
        }
    }

    // MARK: Queries

    public static func areas(_ context: ModelContext) throws -> [Area] {
        try context.fetch(FetchDescriptor<Area>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.name)]))
    }

    public static func area(named name: String, in context: ModelContext) throws -> Area? {
        let lower = name.lowercased()
        return try areas(context).first { $0.name.lowercased() == lower }
    }

    public static func todo(id: UUID, in context: ModelContext) throws -> Todo? {
        var d = FetchDescriptor<Todo>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    public static func note(id: UUID, in context: ModelContext) throws -> Note? {
        var d = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// Todos planned for `day`, plus open todos from earlier days (carried over), ordered for display.
    public static func todos(for day: Date, includeOverdue: Bool = true, in context: ModelContext) throws -> [Todo] {
        let start = Calendar.current.startOfDay(for: day)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start)!
        let all = try context.fetch(FetchDescriptor<Todo>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.createdAt)]))
        return all.filter { todo in
            guard let d = todo.day else { return false }
            if d >= start && d < end { return true }
            return includeOverdue && d < start && !todo.isDone && Calendar.current.isDateInToday(day)
        }
    }

    public static func inbox(in context: ModelContext) throws -> [Todo] {
        try context.fetch(FetchDescriptor<Todo>(
            predicate: #Predicate { $0.day == nil && $0.isDone == false },
            sortBy: [SortDescriptor(\.order), SortDescriptor(\.createdAt)]
        ))
    }

    public static func notes(in context: ModelContext) throws -> [Note] {
        // SwiftData can't sort by a Bool, so pinned-first is applied here (stable).
        let byDate = try context.fetch(FetchDescriptor<Note>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))
        return byDate.filter(\.pinned) + byDate.filter { !$0.pinned }
    }

    /// Order value that puts a new item after the existing ones.
    public static func nextOrder(_ todos: [Todo]) -> Double {
        (todos.map(\.order).max() ?? 0) + 1
    }
}
