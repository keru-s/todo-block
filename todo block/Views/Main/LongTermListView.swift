//
//  LongTermListView.swift
//  todo block
//
//  Created by Codex on 2026/2/16.
//

import SwiftData
import SwiftUI

struct LongTermListView: View {
    var isActiveContext: Bool = true

    @State private var participation: TodoListParticipationModule

    private var selectionManager: SelectionManager { participation.selectionManager }

    init(isActiveContext: Bool = true) {
        self.isActiveContext = isActiveContext
        let actionModule = TodoListActionModule(
            store: .shared,
            selectionManager: SelectionManager(historyContext: .longTerm),
            commandScope: .longTerm
        )
        _participation = State(
            initialValue: TodoListParticipationModule(
                actionModule: actionModule,
                participationIdentity: .longTerm
            )
        )
    }

    @State private var projection = TodoEditorProjection()
    private var editorSections: [TodoEditorSectionSnapshot] {
        projection.sections(.longTerm, selection: selectionManager)
    }

    var body: some View {
        MainListEditor(
            sections: editorSections,
            emptyTitle: "暂无长期待办",
            participation: participation,
            isActiveContext: isActiveContext
        ) { EmptyView() }
        .onAppear {
            participation.appear(isActive: isActiveContext)
        }
        .onChange(of: isActiveContext) { _, newValue in
            participation.update(isActive: newValue)
        }
        .onDisappear {
            participation.update(isActive: false)
        }
    }
}

#Preview {
    let container = TodoPreviewSupport.bootstrap()
    return LongTermListView()
        .modelContainer(container)
}
