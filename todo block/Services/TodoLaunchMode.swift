import Foundation

enum TodoLaunchMode: Equatable {
    case daily, backgroundTests
    case isolated(seedRecovery: Bool)

    static let current = TodoLaunchMode(arguments: CommandLine.arguments, bundleID: Bundle.main.bundleIdentifier)

    init(arguments: [String], bundleID: String? = nil) {
        if arguments.contains("-TodoUnitTestHost") || bundleID == "com.insight.to-do-block.background-tests" {
            self = .backgroundTests
        } else if let index = arguments.firstIndex(of: "-UITestRecoveryState") {
            self = .isolated(seedRecovery: arguments.dropFirst(index + 1).first == "seeded")
        } else if arguments.contains("-UITestInMemoryStore") || bundleID == "com.insight.to-do-block.desktop-tests" {
            self = .isolated(seedRecovery: false)
        } else {
            self = .daily
        }
    }

    var inMemory: Bool { self != .daily }
    var recoveryDirectory: String {
        switch self {
        case .daily: "BackupRecovery"
        case .isolated: "UITestBackupRecovery"
        case .backgroundTests: "UnitTestBackupRecovery"
        }
    }
}
