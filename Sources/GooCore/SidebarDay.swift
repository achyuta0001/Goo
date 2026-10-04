import Foundation

/// Which heading a conversation sits under in the window's sidebar, the way
/// Messages and Mail group by recency rather than listing one long column.
public enum SidebarDay: Int, CaseIterable, Comparable, Sendable {
    case today, yesterday, thisWeek, earlier

    public var title: String {
        switch self {
        case .today: return "Today"
        case .yesterday: return "Yesterday"
        case .thisWeek: return "Previous 7 Days"
        case .earlier: return "Earlier"
        }
    }

    public static func of(_ date: Date, now: Date = Date(),
                          calendar: Calendar = .current) -> SidebarDay {
        if calendar.isDate(date, inSameDayAs: now) { return .today }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return .yesterday
        }
        let startOfToday = calendar.startOfDay(for: now)
        if let weekAgo = calendar.date(byAdding: .day, value: -7, to: startOfToday),
           date >= weekAgo {
            return .thisWeek
        }
        return .earlier
    }

    public static func < (lhs: SidebarDay, rhs: SidebarDay) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}
