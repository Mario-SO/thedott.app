import DottModel
import SwiftData

/// iOS has no agent server; nothing to start.
@MainActor
enum PlatformHooks {
    static func didLaunch(container: ModelContainer, calendar: CalendarService) {}
}
