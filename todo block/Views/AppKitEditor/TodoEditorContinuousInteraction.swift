import CoreGraphics
import Foundation

enum TodoEditorContinuousInteractionKind: Equatable { case crossItemSelection, itemDrag }

struct TodoEditorDropRequest: Equatable {
    let destination: TodoDropDestination
    let index, requestedIndentLevel: Int
}

/// 一次连续交互的不可变身份。
///
/// 事件在 AppKit 中可能晚于鼠标松开、Escape 或窗口失焦才送达。调用方
/// 必须把开始时拿到的 token 带回更新和结束入口；过期 token 会被安静忽略。
struct TodoEditorContinuousInteractionToken: Hashable {
    fileprivate let id: UUID
    fileprivate let kind: TodoEditorContinuousInteractionKind

    fileprivate init(id: UUID = UUID(), kind: TodoEditorContinuousInteractionKind) {
        self.id = id
        self.kind = kind
    }
}

@MainActor final class TodoEditorContinuousInteraction {
    struct ActiveState: Equatable {
        let token: TodoEditorContinuousInteractionToken
        let itemId: UUID
        let sectionId: UUID?
        var lastLocation: CGPoint?
        var lastValidLocation: CGPoint?
        var targetItemId: UUID?
        var targetSidebarDestination: SidebarDestination?
        var lastValidDrop: TodoEditorDropRequest?

        var kind: TodoEditorContinuousInteractionKind { token.kind }
    }

    private(set) var activeState: ActiveState?

    var isActive: Bool { activeState != nil }

    @discardableResult func begin(
        kind: TodoEditorContinuousInteractionKind, itemId: UUID, sectionId: UUID? = nil, location: CGPoint? = nil
    ) -> TodoEditorContinuousInteractionToken? {
        guard activeState == nil else { return nil }

        let token = TodoEditorContinuousInteractionToken(kind: kind)
        activeState = ActiveState(
            token: token, itemId: itemId, sectionId: sectionId, lastLocation: location, lastValidLocation: location,
            targetItemId: itemId, targetSidebarDestination: nil, lastValidDrop: nil)
        return token
    }

    @discardableResult func beginCrossItemSelection(itemId: UUID, sectionId: UUID, location: CGPoint? = nil)
        -> TodoEditorContinuousInteractionToken?
    { begin(kind: .crossItemSelection, itemId: itemId, sectionId: sectionId, location: location) }

    @discardableResult func beginItemDrag(itemId: UUID, location: CGPoint? = nil) -> TodoEditorContinuousInteractionToken? {
        begin(kind: .itemDrag, itemId: itemId, location: location)
    }

    @discardableResult func update(
        token: TodoEditorContinuousInteractionToken, itemId: UUID? = nil, location: CGPoint? = nil, targetItemId: UUID? = nil,
        validDrop: TodoEditorDropRequest? = nil, sidebarDestination: SidebarDestination? = nil
    ) -> Bool {
        guard accepts(token: token, itemId: itemId) else { return false }

        if let location { activeState?.lastLocation = location }
        if let targetItemId {
            activeState?.targetItemId = targetItemId
            activeState?.targetSidebarDestination = nil
            if let location { activeState?.lastValidLocation = location }
            if let validDrop { activeState?.lastValidDrop = validDrop }
        }
        if let sidebarDestination {
            activeState?.targetSidebarDestination = sidebarDestination
            activeState?.targetItemId = nil
        }
        return true
    }

    @discardableResult func clearSidebarTarget(token: TodoEditorContinuousInteractionToken, itemId: UUID? = nil) -> Bool {
        guard accepts(token: token, itemId: itemId) else { return false }
        activeState?.targetSidebarDestination = nil
        return true
    }

    @discardableResult func invalidateTarget(token: TodoEditorContinuousInteractionToken, itemId: UUID? = nil) -> Bool {
        guard accepts(token: token, itemId: itemId) else { return false }
        activeState?.targetItemId = nil
        activeState?.targetSidebarDestination = nil
        activeState?.lastValidDrop = nil
        return true
    }

    func accepts(
        token: TodoEditorContinuousInteractionToken, itemId: UUID? = nil, kind: TodoEditorContinuousInteractionKind? = nil
    ) -> Bool {
        guard let state = activeState, state.token == token, itemId == nil || itemId == state.itemId,
            kind == nil || kind == state.kind
        else { return false }
        return true
    }

    @discardableResult func end(token: TodoEditorContinuousInteractionToken) -> Bool {
        guard accepts(token: token) else { return false }
        activeState = nil
        return true
    }

    @discardableResult func cancel(token: TodoEditorContinuousInteractionToken) -> Bool { end(token: token) }
}

enum TodoEditorCrossItemDragBoundary {
    static func hasExitedTextSelectionRegion(
        at location: CGPoint, rowFrame: CGRect, titleFrame: CGRect, horizontalProtection: CGFloat
    ) -> Bool {
        guard rowFrame.minY <= location.y, location.y <= rowFrame.maxY else { return true }

        let leadingBoundary = titleFrame.minX - horizontalProtection
        let trailingBoundary = titleFrame.maxX + horizontalProtection
        return location.x < leadingBoundary || trailingBoundary < location.x
    }
}
