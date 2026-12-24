import SwiftData

@MainActor enum TodoPreviewSupport {
    static let sharedContainer = try! TodoModelContainerFactory.makeContainer(inMemory: true)

    @discardableResult static func bootstrap() -> ModelContainer {
        TodoStore.shared.initialize(with: sharedContainer.mainContext)
        return sharedContainer
    }
}
