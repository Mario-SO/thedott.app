import DottDesign
import DottModel
import SwiftUI

/// Seven day pills for the week: the selected one raised, dots for its events.
/// Swipe sideways for the previous / next week.
struct CalendarWeekStrip: View {
    var days: [Date]
    var selected: Date
    var events: [DayEvent]
    var onSelect: (Date) -> Void
    var onShiftWeek: (Bool) -> Void

    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(days, id: \.self) { day in
                pill(day)
            }
        }
        .padding(4)
        .dottGlass(cornerRadius: 20)
        .gesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    guard abs(value.translation.width) > 50, abs(value.translation.width) > abs(value.translation.height) else { return }
                    onShiftWeek(value.translation.width < 0)
                }
        )
    }

    private func pill(_ day: Date) -> some View {
        let isSelected = CalMath.isSameDay(day, selected)
        let isToday = CalMath.isToday(day)
        let colors = events
            .filter { $0.overlaps(day: day) }
            .prefix(3)
            .map(\.color)

        return Button {
            onSelect(day)
        } label: {
            VStack(spacing: 3) {
                Text(day.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                    .font(DottFont.label(8.5))
                    .tracking(0.6)
                    .foregroundStyle(isSelected || isToday ? Dott.accent : Dott.inkSoft)
                Text(day.formatted(.dateTime.day()))
                    .font(DottFont.display(22))
                    .foregroundStyle(isToday ? Dott.accent : Dott.ink)
                HStack(spacing: 2.5) {
                    ForEach(Array(colors.enumerated()), id: \.offset) { _, color in
                        Circle().fill(color).frame(width: 4, height: 4)
                    }
                }
                .frame(height: 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Dott.raised)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Dott.accent.opacity(0.35), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.08), radius: 6, y: 3)
                        .matchedGeometryEffect(id: "selected", in: namespace)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
