import SwiftData
import XCTest
@testable import todo_block

@MainActor
enum TestStore {
    static func memory() throws -> ModelContainer {
        try TodoModelContainerFactory.makeContainer(inMemory: true)
    }

    static func reopen(in directory: URL) throws -> ModelContainer {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        let file = directory.appending(path: "TodoStore.sqlite").resolvingSymlinksInPath()
        guard file.isFileURL, file.pathComponents.starts(with: root.pathComponents),
              file.pathComponents.count > root.pathComponents.count + 1 else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let schema = Schema([TodoItem.self, DaySection.self, TodoBackupConsumptionState.self])
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: file)])
    }
}
