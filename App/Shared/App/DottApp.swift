import DottDesign
import DottModel
import SwiftData
import SwiftUI

@main
struct DottApp: App {
    let container: ModelContainer
    @State private var calendar = CalendarService()
    @State private var model = AppModel()

    init() {
        let storage: DottStore.Storage = DottStore.cloudKitEnabledInBuild ? .cloud : .local
        do {
            container = try DottStore.makeContainer(storage)
        } catch {
            fatalError("Dott couldn't open its store: \(error)")
        }
        Self.seedOnFirstRun(container.mainContext)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(calendar)
                .environment(model)
                .tint(Dott.accent)
                .task { PlatformHooks.didLaunch(container: container, calendar: calendar) }
        }
        .modelContainer(container)
        #if os(macOS)
        .defaultSize(width: 1360, height: 860)
        .windowToolbarStyle(.unified(showsTitle: false))
        #endif

        #if os(macOS)
        Settings {
            DottSettingsView()
                .environment(calendar)
                .modelContainer(container)
        }
        #endif
    }

    /// Gives a brand-new store the sample lists, todos and notes so the app isn't
    /// empty on first launch. Skipped when anything exists (including synced data).
    @MainActor
    private static func seedOnFirstRun(_ context: ModelContext) {
        let key = "didSeedSampleData"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        let existing = (try? context.fetchCount(FetchDescriptor<Todo>())) ?? 0
        guard existing == 0 else { return }
        SampleData.seed(context, day: Date())
        try? context.save()
    }
}
