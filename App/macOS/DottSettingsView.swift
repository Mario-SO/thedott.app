import AppKit
import DottDesign
import DottModel
import SwiftUI

/// Settings (⌘,): General (calendar access, iCloud) and Agents.
struct DottSettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettingsPane()
            }
            Tab("Agents", systemImage: "sparkles") {
                AgentsSettingsPane()
            }
        }
        .frame(width: 640, height: 620)
        .tint(Dott.accent)
    }
}

/// Settings ▸ General: what Dott may reach, and where it keeps your data.
private struct GeneralSettingsPane: View {
    @Environment(CalendarService.self) private var calendar
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    switch calendar.access {
                    case .granted:
                        Label("Allowed", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Dott.green)
                    case .unknown:
                        Button("Allow Calendar Access") {
                            Task { await calendar.requestAccess() }
                        }
                    case .denied:
                        Button("Open System Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                                openURL(url)
                            }
                        }
                    }
                } label: {
                    Text("Calendar access")
                    Text(calendarSubtitle)
                }
            } header: {
                Text("Calendar")
            } footer: {
                Text("Dott shows the calendars already on this Mac (iCloud, Google, Exchange and others in System Settings ▸ Internet Accounts) next to your todos and notes.")
                    .foregroundStyle(.secondary)
            }

            Section("Sync") {
                LabeledContent {
                    Text(DottStore.cloudKitEnabledInBuild ? "On" : "Off")
                        .foregroundStyle(.secondary)
                } label: {
                    Text("iCloud")
                    Text(DottStore.cloudKitEnabledInBuild
                        ? "Your todos, notes and lists sync through your iCloud account to Dott on your other devices."
                        : "This build keeps your todos, notes and lists on this Mac only.")
                }
            }
        }
        .formStyle(.grouped)
    }

    private var calendarSubtitle: String {
        switch calendar.access {
        case .granted: "Dott can show and add events."
        case .unknown: "Dott hasn't asked yet."
        case .denied: "Turned off. Allow Dott in Privacy & Security ▸ Calendars."
        }
    }
}
