import Foundation
import SwiftData

extension TodoStore {
    /// 幂等：onAppear 可能多次触发（窗口重建等），只播种一次。
    func loadMainWindow(in context: ModelContext, arguments: [String] = CommandLine.arguments) {
        let openingStore = modelContext !== context
        initialize(with: context)
        guard openingStore, arguments.contains("-UITestInMemoryStore"),
            context.container.configurations.allSatisfy(\.isStoredInMemoryOnly), validTodoItems.isEmpty, validDaySections.isEmpty
        else { return }

        var sectionTitle: String?
        let entries: [MarkdownTodoEntry]
        if arguments.contains("-UITestSeedContent") {
            sectionTitle = "守卫分组"
            entries = [MarkdownTodoEntry(title: "守卫待办", isCompleted: false, indentLevel: 0)]
        } else if arguments.contains("-UITestSeedCopyMarkdown") {
            entries = ["Alpha", "Beta", "Gamma"].map { MarkdownTodoEntry(title: $0, isCompleted: false, indentLevel: 0) }
        } else {
            #if DEBUG
                guard let outline = ProcessInfo.processInfo.environment["TODO_UI_TEST_OUTLINE"] else { return }
                entries = MarkdownTodoCodec.decode(outline)
                guard !entries.isEmpty else { return }
            #else
                return
            #endif
        }

        let today = Calendar.current.startOfDay(for: .now)
        let (section, _) = ensureSectionMaterialized(for: today)
        if let sectionTitle { section.title = sectionTitle }

        for (index, entry) in entries.enumerated() {
            let item = TodoItem(
                title: entry.title, isCompleted: entry.isCompleted, indentLevel: entry.indentLevel, sortOrder: Double(index + 1),
                dayDate: today)
            cache(item)
            context.insert(item)
        }
        refreshTrigger += 1
        scheduleSave()
    }
}
