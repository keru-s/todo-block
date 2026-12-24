import Foundation
import SwiftData

@Model final class TodoBackupConsumptionState {
    @Attribute(.unique) var id: String = "exact-restore"
    var token: UUID = UUID()

    init(token: UUID) { self.token = token }
}
