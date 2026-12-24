import SwiftUI

struct TodoDisplayCommands: Commands {
    @AppStorage(TodoAppearance.preferenceKey) private var appearance = TodoAppearance.system
    @AppStorage(SidebarWaterlight.preferenceKey) private var showsWaterlight = SidebarWaterlight.defaultVisible

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Toggle("显示侧栏水光", isOn: $showsWaterlight)
            Menu("外观") {
                Picker("外观", selection: $appearance) {
                    Text("跟随系统").tag(TodoAppearance.system)
                    Text("浅色").tag(TodoAppearance.light)
                    Text("深色").tag(TodoAppearance.dark)
                }
                .pickerStyle(.inline)
            }
        }
    }
}

struct SidebarWaterlight: View {
    static let preferenceKey = "showsSidebarWaterlight"
    static let defaultVisible = true

    static func height(available: CGFloat, enabled: Bool) -> CGFloat? {
        enabled && available >= 44 ? min(148, available) : nil
    }

    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(Self.preferenceKey) private var showsWaterlight = SidebarWaterlight.defaultVisible

    var body: some View {
        GeometryReader { geometry in
            if let height = Self.height(available: geometry.size.height, enabled: showsWaterlight) {
                Image("SidebarWaterlight")
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: height, alignment: .bottom)
                    .clipped()
                    .mask(
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black.opacity(0.08), location: 0.166),
                            .init(color: .black.opacity(0.88), location: 0.736),
                            .init(color: .black, location: 0.92)
                        ], startPoint: .top, endPoint: .bottom)
                    )
                    .opacity(colorScheme == .dark ? 0.8 : 0.82)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
    }
}

struct SidebarCalendar: View {
    let year: Int
    let month: Int
    let referenceDay: Date
    let markedDates: [Date]
    let isActive: Bool
    private let calendar = Calendar.current

    var body: some View {
        if let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
           let days = calendar.range(of: .day, in: .month, for: start) {
            let offset = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
            let marked = Set(markedDates.compactMap { date in
                calendar.isDate(date, equalTo: start, toGranularity: .month)
                    ? calendar.component(.day, from: date) : nil
            })
            let today = calendar.isDate(referenceDay, equalTo: start, toGranularity: .month)
                ? calendar.component(.day, from: referenceDay) : nil
            let weekdays = calendar.veryShortStandaloneWeekdaySymbols
            Grid(horizontalSpacing: 0, verticalSpacing: 4) {
                GridRow {
                    ForEach(0..<7) { column in
                        Text(weekdays[(column + calendar.firstWeekday - 1) % 7])
                            .font(.caption)
                            .foregroundStyle(TodoDesignTokens.secondaryText)
                            .frame(maxWidth: .infinity, minHeight: 22)
                    }
                }
                ForEach(0..<((days.count + offset + 6) / 7), id: \.self) { week in
                    GridRow {
                        ForEach(0..<7) { column in
                            let day = week * 7 + column - offset + 1
                            let selected = day == today && isActive
                            Text(days.contains(day) ? "\(day)" : "")
                                .font(.callout.monospacedDigit().weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? TodoDesignTokens.windowBackground : TodoDesignTokens.text)
                                .frame(maxWidth: .infinity, minHeight: 25)
                                .background {
                                    if day == today {
                                        Circle()
                                            .fill(selected ? TodoDesignTokens.tint : .clear)
                                            .strokeBorder(TodoDesignTokens.tint)
                                    }
                                }
                                .overlay(alignment: .bottom) {
                                    if marked.contains(day), day != today {
                                        Circle().fill(TodoDesignTokens.tint).frame(width: 3, height: 3)
                                    }
                                }
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
        }
    }
}
