//
//  TodoEditorContinuousInteraction.swift
//  todo block
//

import CoreGraphics
import Foundation

enum TodoEditorContinuousInteractionKind: Equatable {
    case crossItemSelection
    case itemDrag
}

/// 指针在可见列表中请求的落点。实际插入位置和层级由整组拖放规则计算。
/// 拖出列表时保留最后一个可用请求，松手时用最新的列表重新核对。
struct TodoEditorDropRequest: Equatable {
    let destination: TodoDropDestination
    let index: Int
    let requestedIndentLevel: Int
}

/// 一次连续交互的不可变身份。
///
/// 事件在 AppKit 中可能晚于鼠标松开、Escape 或窗口失焦才送达。调用方
/// 必须把开始时拿到的 token 带回更新和结束入口；过期 token 会被安静忽略。
struct TodoEditorContinuousInteractionToken: Hashable {
    fileprivate let id: UUID
    fileprivate let kind: TodoEditorContinuousInteractionKind

    fileprivate init(
        id: UUID = UUID(),
        kind: TodoEditorContinuousInteractionKind
    ) {
        self.id = id
        self.kind = kind
    }
}

@MainActor
final class TodoEditorContinuousInteraction {
    struct ActiveState: Equatable {
        let token: TodoEditorContinuousInteractionToken
        let itemId: UUID
        let sectionId: UUID?
        var lastLocation: CGPoint?
        var lastValidLocation: CGPoint?
        var targetItemId: UUID?
        var targetSidebarDestination: SidebarDestination?
        var lastValidDrop: TodoEditorDropRequest?

        var kind: TodoEditorContinuousInteractionKind {
            token.kind
        }
    }

    private(set) var activeState: ActiveState?

    var isActive: Bool {
        activeState != nil
    }

    @discardableResult
    func begin(
        kind: TodoEditorContinuousInteractionKind,
        itemId: UUID,
        sectionId: UUID? = nil,
        location: CGPoint? = nil
    ) -> TodoEditorContinuousInteractionToken? {
        guard activeState == nil else { return nil }

        let token = TodoEditorContinuousInteractionToken(kind: kind)
        activeState = ActiveState(
            token: token,
            itemId: itemId,
            sectionId: sectionId,
            lastLocation: location,
            lastValidLocation: location,
            targetItemId: itemId,
            targetSidebarDestination: nil,
            lastValidDrop: nil
        )
        return token
    }

    @discardableResult
    func beginCrossItemSelection(
        itemId: UUID,
        sectionId: UUID,
        location: CGPoint? = nil
    ) -> TodoEditorContinuousInteractionToken? {
        begin(
            kind: .crossItemSelection,
            itemId: itemId,
            sectionId: sectionId,
            location: location
        )
    }

    @discardableResult
    func beginItemDrag(
        itemId: UUID,
        location: CGPoint? = nil
    ) -> TodoEditorContinuousInteractionToken? {
        begin(kind: .itemDrag, itemId: itemId, location: location)
    }

    /// 更新交互并可选地记录一个新的有效位置。
    ///
    /// `targetItemId == nil` 表示这次鼠标事件没有命中有效目标。交互本身
    /// 仍保持活动，但最后有效位置和目标不会被无效事件覆盖，这样自动滚动
    /// 和鼠标松开时仍能使用最后一份可靠信息。
    @discardableResult
    func update(
        token: TodoEditorContinuousInteractionToken,
        itemId: UUID? = nil,
        location: CGPoint? = nil,
        targetItemId: UUID? = nil,
        validDrop: TodoEditorDropRequest? = nil,
        sidebarDestination: SidebarDestination? = nil
    ) -> Bool {
        guard accepts(token: token, itemId: itemId) else { return false }

        if let location {
            activeState?.lastLocation = location
        }
        if let targetItemId {
            activeState?.targetItemId = targetItemId
            activeState?.targetSidebarDestination = nil
            if let location {
                activeState?.lastValidLocation = location
            }
            if let validDrop {
                activeState?.lastValidDrop = validDrop
            }
        }
        if let sidebarDestination {
            activeState?.targetSidebarDestination = sidebarDestination
            activeState?.targetItemId = nil
        }
        return true
    }

    @discardableResult
    func clearSidebarTarget(
        token: TodoEditorContinuousInteractionToken,
        itemId: UUID? = nil
    ) -> Bool {
        guard accepts(token: token, itemId: itemId) else { return false }
        activeState?.targetSidebarDestination = nil
        return true
    }

    /// 目标已经离开界面或被删除；保留过程身份供调用方完成统一取消。
    @discardableResult
    func invalidateTarget(
        token: TodoEditorContinuousInteractionToken,
        itemId: UUID? = nil
    ) -> Bool {
        guard accepts(token: token, itemId: itemId) else { return false }
        activeState?.targetItemId = nil
        activeState?.targetSidebarDestination = nil
        activeState?.lastValidDrop = nil
        return true
    }

    func accepts(
        token: TodoEditorContinuousInteractionToken,
        itemId: UUID? = nil,
        kind: TodoEditorContinuousInteractionKind? = nil
    ) -> Bool {
        guard let state = activeState,
              state.token == token,
              itemId == nil || itemId == state.itemId,
              kind == nil || kind == state.kind
        else { return false }
        return true
    }

    /// 正常结束一次交互，并让 token 立即失效。
    @discardableResult
    func end(token: TodoEditorContinuousInteractionToken) -> Bool {
        guard accepts(token: token) else { return false }
        activeState = nil
        return true
    }

    /// 取消一次交互，并让 token 立即失效。
    @discardableResult
    func cancel(token: TodoEditorContinuousInteractionToken) -> Bool {
        end(token: token)
    }
}
