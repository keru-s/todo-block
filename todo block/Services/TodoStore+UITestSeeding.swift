//
//  TodoStore+UITestSeeding.swift
//  todo block
//
//  UI 测试专用的数据播种入口。
//  让 todoItemsCache / modelContext / refreshTrigger 的直写留在 friendship 边界内
//  （见 docs/agents/architecture.md），app 层的 ContentSeedUITestHook 只调用这里。
//

import Foundation
import SwiftData

extension TodoStore {
    /// 只在启用内存容器和明确指定测试数据时播种。
    /// 直写 cache + modelContext，刻意不经过 undoManager——
    /// 撤销可用状态应只来自测试里真实的一次 UI 编辑。
    /// 幂等：onAppear 可能多次触发（窗口重建等），只播种一次。
    func seedUITestContentIfNeeded() {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-UITestInMemoryStore"),
              validTodoItems.isEmpty, validDaySections.isEmpty,
              let modelContext,
              modelContext.container.configurations.allSatisfy(\.isStoredInMemoryOnly)
        else { return }

        var sectionTitle: String?
        let entries: [MarkdownTodoEntry]
        if arguments.contains("-UITestSeedContent") {
            sectionTitle = "守卫分组"
            entries = [MarkdownTodoEntry(title: "守卫待办", isCompleted: false, indentLevel: 0)]
        } else if arguments.contains("-UITestSeedCopyMarkdown") {
            entries = ["Alpha", "Beta", "Gamma"].map {
                MarkdownTodoEntry(title: $0, isCompleted: false, indentLevel: 0)
            }
        } else {
            #if DEBUG
            // 用清单描述层级和勾选状态，避免测试准备依赖剪贴板或窗口焦点。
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
                title: entry.title, isCompleted: entry.isCompleted, indentLevel: entry.indentLevel,
                sortOrder: Double(index + 1), dayDate: today
            )
            todoItemsCache[item.id] = item
            modelContext.insert(item)
        }
        refreshTrigger += 1
        scheduleSave()
    }
}
