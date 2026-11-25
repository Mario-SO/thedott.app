import DottDesign
import DottModel
import SwiftData
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    @Query(sort: [SortDescriptor(\Area.order), SortDescriptor(\Area.name)]) private var areas: [Area]
    @Query(filter: #Predicate<Todo> { $0.day == nil && $0.isDone == false }) private var inbox: [Todo]
    @Query private var allTodos: [Todo]

    var body: some View {
        @Bindable var model = model
        List(selection: $model.section) {
            Section {
                Label("Today", systemImage: "sun.max")
                    .badge(todayCount)
                    .tag(AppModel.Section.today)
                Label("Calendar", systemImage: "calendar")
                    .tag(AppModel.Section.calendar)
                Label("Notes", systemImage: "doc.text")
                    .tag(AppModel.Section.notes)
                Label("Inbox", systemImage: "tray")
                    .badge(inbox.count)
                    .tag(AppModel.Section.inbox)
            }

            Section("Lists") {
                ForEach(areas) { area in
                    Label {
                        Text(area.name)
                    } icon: {
                        Image(systemName: area.symbol)
                            .foregroundStyle(Dott.color(named: area.colorName))
                    }
                    .badge((area.todos ?? []).filter { !$0.isDone }.count)
                    .tag(AppModel.Section.area(area.id))
                    .contextMenu {
                        Button("Delete List", role: .destructive) { context.delete(area) }
                    }
                }
                Button {
                    let area = Area(name: "New List", colorName: Dott.paletteNames[areas.count % 5], order: Double(areas.count + 1))
                    context.insert(area)
                    model.section = .area(area.id)
                } label: {
                    Label("New List", systemImage: "plus")
                        .foregroundStyle(Dott.inkSoft)
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Dott")
    }

    private var todayCount: Int {
        let start = Calendar.current.startOfDay(for: Date())
        return allTodos.filter { !$0.isDone && ($0.day.map { $0 <= start } ?? false) }.count
    }
}

/// Phone: the lists overview (the Lists tab).
struct ListsScreen: View {
    @Query(sort: [SortDescriptor(\Area.order), SortDescriptor(\Area.name)]) private var areas: [Area]

    var body: some View {
        List {
            NavigationLink { AreaScreen(areaID: nil) } label: { Label("Inbox", systemImage: "tray") }
            Section("Lists") {
                ForEach(areas) { area in
                    NavigationLink { AreaScreen(areaID: area.id) } label: {
                        Label { Text(area.name) } icon: {
                            Image(systemName: area.symbol).foregroundStyle(Dott.color(named: area.colorName))
                        }
                    }
                }
            }
        }
        .navigationTitle("Lists")
    }
}
