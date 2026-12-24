import Foundation

enum SidebarDestination: Hashable {
    case month(year: Int, month: Int)
    case longTerm
}
