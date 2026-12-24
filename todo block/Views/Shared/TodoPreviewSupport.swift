import SwiftData

@MainActor
enum TodoPreviewSupport {
    // 并发预览共用上下文，避免切换数据源重置正在展示的待办。
    static let sharedContainer = try! TodoModelContainerFactory.makeContainer(inMemory: true)

    @discardableResult
    static func bootstrap() -> ModelContainer {
        TodoStore.shared.initialize(with: sharedContainer.mainContext)
        return sharedContainer
    }
}
