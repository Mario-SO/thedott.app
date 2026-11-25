import DottDesign
import DottModel
import SwiftData
import SwiftUI

/// Mac and iPad: a sidebar with the sections and lists, and the screen beside it.
/// iPhone (compact width): a tab bar.
struct RootView: View {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    var body: some View {
        #if os(iOS)
        if sizeClass == .compact {
            PhoneTabs()
        } else {
            SplitRoot()
        }
        #else
        SplitRoot()
        #endif
    }
}

struct SplitRoot: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
        } detail: {
            SectionScreen(section: model.section ?? .today)
        }
        .background(Dott.canvas)
    }
}

/// The screen for a sidebar section.
struct SectionScreen: View {
    var section: AppModel.Section

    var body: some View {
        switch section {
        case .today: TodayScreen()
        case .calendar: CalendarScreen()
        case .notes: NotesScreen()
        case .inbox: AreaScreen(areaID: nil)
        case .area(let id): AreaScreen(areaID: id)
        }
    }
}

struct PhoneTabs: View {
    var body: some View {
        TabView {
            Tab("Today", systemImage: "sun.max") {
                NavigationStack { TodayScreen() }
            }
            Tab("Calendar", systemImage: "calendar") {
                NavigationStack { CalendarScreen() }
            }
            Tab("Notes", systemImage: "doc.text") {
                NavigationStack { NotesScreen() }
            }
            Tab("Lists", systemImage: "checklist") {
                NavigationStack { ListsScreen() }
            }
        }
    }
}
