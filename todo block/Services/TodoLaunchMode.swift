/// 测试模式同时隔离 SwiftData 和导入恢复点。
enum TodoLaunchMode: Equatable {
    case daily
    case backgroundTests
    case isolated(seedRecovery: Bool)

    static let current = TodoLaunchMode(arguments: CommandLine.arguments)

    init(arguments: [String]) {
        if arguments.contains("-TodoUnitTestHost") {
            self = .backgroundTests
        } else if let index = arguments.firstIndex(of: "-UITestRecoveryState") {
            self = .isolated(seedRecovery: arguments.dropFirst(index + 1).first == "seeded")
        } else if arguments.contains("-UITestInMemoryStore") {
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
