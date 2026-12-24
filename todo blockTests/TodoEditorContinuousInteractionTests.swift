import CoreGraphics
import XCTest
@testable import todo_block

@MainActor
final class TodoEditorContinuousInteractionTests: XCTestCase {
    func testAllInteractionTransitionsRespectOwnershipAndExpiration() throws {
        let kinds: [TodoEditorContinuousInteractionKind] = [.itemDrag, .crossItemSelection]
        for oldKind in kinds {
            for currentKind in kinds {
                for cancelled in [false, true] {
                    let state = TodoEditorContinuousInteraction()
                    let id = UUID(), other = UUID()
                    let old = try XCTUnwrap(state.begin(kind: oldKind, itemId: id))
                    XCTAssertTrue(cancelled ? state.cancel(token: old) : state.end(token: old))
                    let current = try XCTUnwrap(state.begin(kind: currentKind, itemId: id))
                    let initial = state.activeState
                    for kind in kinds { XCTAssertNil(state.begin(kind: kind, itemId: other)) }
                    for token in [old, current] {
                        for item in [nil, id, other] {
                            let allowed = token == current && (item == nil || item == id)
                            for kind in kinds {
                                XCTAssertEqual(state.accepts(token: token, itemId: item, kind: kind),
                                               allowed && kind == currentKind)
                            }
                            let previous = state.activeState
                            XCTAssertEqual(state.update(token: token, itemId: item, targetItemId: other), allowed)
                            XCTAssertEqual(state.update(token: token, itemId: item, sidebarDestination: .longTerm), allowed)
                            XCTAssertEqual(state.clearSidebarTarget(token: token, itemId: item), allowed)
                            XCTAssertEqual(state.invalidateTarget(token: token, itemId: item), allowed)
                            if !allowed { XCTAssertEqual(state.activeState, previous) }
                            XCTAssertEqual(state.activeState?.token, initial?.token)
                            XCTAssertEqual(state.activeState?.itemId, initial?.itemId)
                        }
                    }
                    XCTAssertFalse(state.cancel(token: old))
                    XCTAssertFalse(state.end(token: old))
                    XCTAssertTrue(state.end(token: current))
                    XCTAssertFalse(state.update(token: current))
                    XCTAssertNil(state.activeState)
                }
            }
        }
    }

    func testOnlyOneContinuousInteractionCanBeActive() {
        let interaction = TodoEditorContinuousInteraction()
        let itemId = UUID()
        let sectionId = UUID()

        let selectionToken = interaction.beginCrossItemSelection(
            itemId: itemId,
            sectionId: sectionId,
            location: CGPoint(x: 10, y: 20)
        )

        XCTAssertNotNil(selectionToken)
        XCTAssertNil(interaction.beginItemDrag(itemId: UUID()))
        XCTAssertEqual(interaction.activeState?.kind, .crossItemSelection)
        XCTAssertEqual(interaction.activeState?.itemId, itemId)
        XCTAssertEqual(interaction.activeState?.sectionId, sectionId)
    }

    func testInvalidTargetDoesNotReplaceLastValidMouseLocation() throws {
        let interaction = TodoEditorContinuousInteraction()
        let itemId = UUID()
        let token = try XCTUnwrap(
            interaction.beginCrossItemSelection(
                itemId: itemId,
                sectionId: UUID(),
                location: CGPoint(x: 1, y: 2)
            )
        )

        XCTAssertTrue(
            interaction.update(
                token: token,
                itemId: itemId,
                location: CGPoint(x: 3, y: 4),
                targetItemId: UUID()
            )
        )
        let lastValidLocation = interaction.activeState?.lastValidLocation
        let targetItemId = interaction.activeState?.targetItemId

        XCTAssertTrue(
            interaction.update(
                token: token,
                itemId: itemId,
                location: CGPoint(x: 100, y: 200),
                targetItemId: nil
            )
        )
        XCTAssertEqual(interaction.activeState?.lastValidLocation, lastValidLocation)
        XCTAssertEqual(interaction.activeState?.targetItemId, targetItemId)
    }

    func testEndingOrCancellingMakesLateEventsNoOps() throws {
        let interaction = TodoEditorContinuousInteraction()
        let itemId = UUID()
        let token = try XCTUnwrap(
            interaction.beginCrossItemSelection(
                itemId: itemId,
                sectionId: UUID()
            )
        )

        XCTAssertTrue(interaction.end(token: token))
        XCTAssertFalse(interaction.isActive)
        XCTAssertFalse(interaction.update(token: token, itemId: itemId, targetItemId: UUID()))
        XCTAssertFalse(interaction.end(token: token))
        XCTAssertFalse(interaction.cancel(token: token))
    }

    func testCancelInvalidatesTokenAndPreservesTheProcessBoundary() throws {
        let interaction = TodoEditorContinuousInteraction()
        let selectionToken = try XCTUnwrap(
            interaction.beginCrossItemSelection(
                itemId: UUID(),
                sectionId: UUID()
            )
        )

        XCTAssertTrue(interaction.cancel(token: selectionToken))
        let itemDragToken = try XCTUnwrap(interaction.beginItemDrag(itemId: UUID()))
        XCTAssertNotEqual(selectionToken, itemDragToken)
        XCTAssertEqual(interaction.activeState?.kind, .itemDrag)
    }

    func testItemDragKeepsLastValidDropWhenPointerLeavesTheEditor() throws {
        let interaction = TodoEditorContinuousInteraction()
        let itemId = UUID()
        let firstLocation = CGPoint(x: 20, y: 30)
        let token = try XCTUnwrap(
            interaction.beginItemDrag(itemId: itemId, location: firstLocation)
        )
        let destination = TodoDropDestination.longTerm(isUrgent: false)
        let drop = TodoEditorDropRequest(
            destination: destination,
            index: 2,
            requestedIndentLevel: 1
        )

        XCTAssertTrue(
            interaction.update(
                token: token,
                itemId: itemId,
                location: CGPoint(x: 40, y: 50),
                targetItemId: UUID(),
                validDrop: drop
            )
        )
        XCTAssertEqual(interaction.activeState?.lastValidDrop, drop)

        let outsideLocation = CGPoint(x: 900, y: 1_200)
        XCTAssertTrue(
            interaction.update(
                token: token,
                itemId: itemId,
                location: outsideLocation
            )
        )
        XCTAssertEqual(interaction.activeState?.lastLocation, outsideLocation)
        XCTAssertEqual(interaction.activeState?.lastValidDrop, drop)
        XCTAssertEqual(interaction.activeState?.lastValidLocation, CGPoint(x: 40, y: 50))
    }

    func testInvalidatingAnItemDragTargetClearsTargetAndLateEventsAreIgnored() throws {
        let interaction = TodoEditorContinuousInteraction()
        let itemId = UUID()
        let token = try XCTUnwrap(interaction.beginItemDrag(itemId: itemId))

        XCTAssertTrue(interaction.invalidateTarget(token: token, itemId: itemId))
        XCTAssertNil(interaction.activeState?.targetItemId)
        XCTAssertNil(interaction.activeState?.lastValidDrop)
        XCTAssertTrue(interaction.cancel(token: token))
        XCTAssertFalse(
            interaction.update(
                token: token,
                itemId: itemId,
                location: .zero
            )
        )
    }

    func testItemDragTracksSidebarTargetUntilItIsCleared() throws {
        let interaction = TodoEditorContinuousInteraction()
        let itemId = UUID()
        let token = try XCTUnwrap(interaction.beginItemDrag(itemId: itemId))
        let destination = SidebarDestination.month(year: 2026, month: 8)

        XCTAssertTrue(
            interaction.update(
                token: token,
                itemId: itemId,
                location: .zero,
                sidebarDestination: destination
            )
        )
        XCTAssertEqual(interaction.activeState?.targetSidebarDestination, destination)
        XCTAssertNil(interaction.activeState?.targetItemId)

        XCTAssertTrue(interaction.clearSidebarTarget(token: token, itemId: itemId))
        XCTAssertNil(interaction.activeState?.targetSidebarDestination)
        XCTAssertTrue(interaction.cancel(token: token))
    }
}
