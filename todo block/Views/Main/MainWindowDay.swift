import AppKit
import Combine
import Observation

/// 主窗口共用的本地日期。日期变化只刷新显示，不改变用户正在浏览的月份。
@MainActor
@Observable
final class MainWindowDay {
    private(set) var date: Date
    private let now: () -> Date
    @ObservationIgnored private var subscription: AnyCancellable?

    init(
        now: @escaping () -> Date = { .now },
        notifications: NotificationCenter = .default,
        workspaceNotifications: NotificationCenter = NSWorkspace.shared.notificationCenter
    ) {
        self.now = now
        date = Calendar.current.startOfDay(for: now())
        let changes: [Notification.Name] = [
            .NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange,
            NSApplication.didBecomeActiveNotification
        ]
        let events = changes.map { notifications.publisher(for: $0) }
            + [workspaceNotifications.publisher(for: NSWorkspace.didWakeNotification)]
        subscription = Publishers.MergeMany(events)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refresh() }
    }

    var month: SidebarDestination {
        let calendar = Calendar.current
        return .month(year: calendar.component(.year, from: date), month: calendar.component(.month, from: date))
    }

    /// 即使系统还没发通知，「今天」也必须按点击时的年月跳转。
    @discardableResult
    func refresh() -> SidebarDestination {
        let current = Calendar.current.startOfDay(for: now())
        if current != date { date = current }
        return month
    }
}
