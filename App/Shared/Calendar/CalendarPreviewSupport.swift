import DottDesign
import DottModel
import SwiftData
import SwiftUI

extension View {
    /// Debug builds only: launch arguments for looking at the screens without
    /// calendar access or clicking around. No effect in release builds.
    ///   -DottSampleCalendar YES          sample events instead of EventKit
    ///   -DottScreen calendar             open the Calendar section (Mac/iPad)
    ///   -DottCalendarMode day|week|month
    @ViewBuilder
    func calendarDebugOverrides() -> some View {
        #if DEBUG
        modifier(CalendarDebugOverrides())
        #else
        self
        #endif
    }
}

#if DEBUG
@MainActor
enum CalendarDebug {
    static let sampleCalendar: CalendarService? =
        UserDefaults.standard.bool(forKey: "DottSampleCalendar") ? CalendarService(samples: SampleData.events) : nil
    static let screen = UserDefaults.standard.string(forKey: "DottScreen")
    static let mode = UserDefaults.standard.string(forKey: "DottCalendarMode").flatMap { AppModel.CalendarMode(rawValue: $0.capitalized) }
    static var applied = false
}

private struct CalendarDebugOverrides: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        Group {
            if let sample = CalendarDebug.sampleCalendar {
                content.environment(sample)
            } else {
                content
            }
        }
        .onAppear {
            guard !CalendarDebug.applied else { return }
            CalendarDebug.applied = true
            if let mode = CalendarDebug.mode { model.calendarMode = mode }
            if CalendarDebug.screen == "calendar" { model.section = .calendar }
        }
    }
}

/// Previews: an in-memory store with the sample week and sample events.
struct CalendarPreviewHost<Content: View>: View {
    var mode: AppModel.CalendarMode = .week
    @ViewBuilder var content: () -> Content

    @State private var container: ModelContainer = {
        let container = try! DottStore.makeContainer(.inMemory)
        SampleData.seed(container.mainContext, day: SampleData.referenceDay)
        return container
    }()
    @State private var calendar = CalendarService(samples: SampleData.events)
    @State private var model: AppModel = {
        let model = AppModel()
        model.day = SampleData.referenceDay
        return model
    }()

    var body: some View {
        content()
            .environment(calendar)
            .environment(model)
            .modelContainer(container)
            .tint(Dott.accent)
            .onAppear { model.calendarMode = mode }
    }
}
#endif
