import DottAgent
import DottModel
import SwiftData

/// macOS launch hook: hands the store and calendar to the agent server, which
/// starts listening if agents are allowed (Settings ▸ Agents). Called each
/// time a window first appears; only the first call does anything.
@MainActor
enum PlatformHooks {
    static func didLaunch(container: ModelContainer, calendar: CalendarService) {
        AgentService.shared.configure(container: container, calendar: calendar)
    }
}
