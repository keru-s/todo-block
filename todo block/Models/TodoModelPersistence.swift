import SwiftData

enum TodoModelContainerFactory {
    static func makeContainer(inMemory: Bool) throws -> ModelContainer {
        let schema = Schema([TodoItem.self, DaySection.self, TodoBackupConsumptionState.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}
