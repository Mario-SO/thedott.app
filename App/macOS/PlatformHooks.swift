import DottModel
import SwiftData

/// macOS launch hook: starts the agent server when agents are allowed. (Placeholder.)
@MainActor
enum PlatformHooks {
    static func didLaunch(container: ModelContainer, calendar: CalendarService) {}
}
