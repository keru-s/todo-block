import Foundation
import Observation

@MainActor @Observable final class TodoListParticipationModule {
    private let actionModule: TodoListActionModule
    private let commandCoordinator: ActiveListCommandCoordinator
    private let participationIdentity: TodoListParticipationIdentity
    private let historyPresentation: TodoHistoryPresentationCoordinator
    private var historyPresentationObservation: TodoHistoryPresentationObservation? = nil
    private let claimsCurrentListWhenFirstActivated, retainsHistoryRevealsWhileInactive: Bool
    private var commandRegistration: TodoListCommandRegistration?
    private var temporaryCommandClaim: TodoListTemporaryCommandClaim?
    private var handledHistoryRevealId: UUID?
    private var ignoredHistoryRevealId: UUID?
    private var historyRevealRequest: TodoHistoryRevealRequest?
    private var hasAppeared = false
    private var editorGeneration = 0
    private var isFinishingInput = false
    private(set) var displayedDate: Date
    private(set) var requiresReopening = false
    private(set) var isActive = false
    private(set) var editorEntry = TodoEditorEntry.readOnly

    var selectionManager: SelectionManager { actionModule.selectionManager }
    var feedback: TodoListFeedback? { actionModule.feedbackPresenter.feedback }
    var isCurrentList: Bool { commandCoordinator.isCurrent(actionModule) }

    init(
        actionModule: TodoListActionModule, commandCoordinator: ActiveListCommandCoordinator? = nil,
        participationIdentity: TodoListParticipationIdentity? = nil,
        historyPresentation: TodoHistoryPresentationCoordinator? = nil, claimsCurrentListWhenFirstActivated: Bool = true,
        retainsHistoryRevealsWhileInactive: Bool = true
    ) {
        self.actionModule = actionModule
        self.commandCoordinator = commandCoordinator ?? .shared
        self.participationIdentity = participationIdentity ?? .ephemeral(UUID())
        self.historyPresentation = historyPresentation ?? .shared
        self.claimsCurrentListWhenFirstActivated = claimsCurrentListWhenFirstActivated
        self.retainsHistoryRevealsWhileInactive = retainsHistoryRevealsWhileInactive
        displayedDate = Calendar.current.startOfDay(for: actionModule.currentDate)
        if actionModule.commandScope?.isDaily == true { actionModule.updateCommandScope(.day(displayedDate)) }
        rebuildEditorEntry()
        actionModule.validateCommands { [weak self] in self?.validateDisplayedDate() ?? false }
        historyPresentationObservation = self.historyPresentation.observeRevealRequests { [weak self] in
            self?.receiveHistoryReveal()
        }
    }

    func appear(isActive: Bool) {
        guard hasAppeared == false else {
            update(isActive: isActive)
            return
        }
        hasAppeared = true
        update(isActive: isActive, claimsCurrentListWhenActivating: claimsCurrentListWhenFirstActivated)
    }

    func update(isActive: Bool) { update(isActive: isActive, claimsCurrentListWhenActivating: true) }

    private func update(isActive: Bool, claimsCurrentListWhenActivating: Bool) {
        defer { receiveHistoryReveal() }
        guard self.isActive != isActive else { return }
        self.isActive = isActive

        if isActive {
            let registration = register()
            if claimsCurrentListWhenActivating { _ = commandCoordinator.claim(registration) }
        } else {
            actionModule.feedbackPresenter.clear()
            if let commandRegistration {
                commandCoordinator.unregister(commandRegistration)
                self.commandRegistration = nil
            }
        }
    }

    @discardableResult func register() -> TodoListCommandRegistration {
        if let commandRegistration { return commandRegistration }
        let registration = commandCoordinator.register(actionModule)
        commandRegistration = registration
        return registration
    }

    func beginTemporaryParticipation() {
        defer { receiveHistoryReveal() }
        guard temporaryCommandClaim == nil else { return }
        if actionModule.commandScope?.isDaily == true {
            displayedDate = Calendar.current.startOfDay(for: actionModule.currentDate)
            actionModule.updateCommandScope(.day(displayedDate))
            actionModule.reconcileSelection()
            requiresReopening = false
            editorGeneration += 1
            rebuildEditorEntry()
        }
        actionModule.feedbackPresenter.clear()
        let registration = register()
        guard let temporaryClaim = commandCoordinator.beginTemporaryClaim(registration) else {
            isActive = false
            return
        }
        temporaryCommandClaim = temporaryClaim
        isActive = true
    }

    func updateTemporaryParticipation(isVisible: Bool) {
        register()
        if isVisible { beginTemporaryParticipation() } else { endTemporaryParticipation() }
    }

    func endTemporaryParticipation() {
        defer { receiveHistoryReveal() }
        actionModule.feedbackPresenter.clear()
        isActive = false
        historyRevealRequest = nil
        if let requestId = handledHistoryRevealId { ignoredHistoryRevealId = requestId }
        guard let temporaryCommandClaim else { return }
        commandCoordinator.endTemporaryClaim(temporaryCommandClaim)
        self.temporaryCommandClaim = nil
    }

    func updateScope(_ scope: TodoClipboardScope) {
        actionModule.updateCommandScope(scope)
        receiveHistoryReveal()
    }

    private func historyRevealMatches(_ request: TodoHistoryRevealRequest) -> Bool {
        switch actionModule.commandScope {
        case .scheduledMonth(let year, let month): request.destination == .month(year: year, month: month)
        case .longTerm: request.destination == .longTerm
        case .day(let displayedDay):
            if case .scheduled(let date) = request.resultDestination.normalized {
                Calendar.current.isDate(date, inSameDayAs: displayedDay)
            } else {
                false
            }
        case nil: false
        }
    }

    func performDirectAction(_ action: (TodoListActionModule) -> Void) {
        guard claimCurrentList() else { return }
        action(actionModule)
    }

    private func receiveHistoryReveal() { receiveHistoryReveal(historyPresentation.revealRequest) }

    private func receiveHistoryReveal(_ request: TodoHistoryRevealRequest?) {
        guard let request else {
            historyRevealRequest = nil
            return
        }
        guard isActive || retainsHistoryRevealsWhileInactive else {
            ignoredHistoryRevealId = request.id
            historyRevealRequest = nil
            return
        }
        guard validateDisplayedDate() else {
            ignoredHistoryRevealId = request.id
            return
        }
        guard ignoredHistoryRevealId != request.id else {
            historyRevealRequest = nil
            return
        }
        historyRevealRequest = request
        guard historyRevealMatches(request) else { return }
        guard isActive, handledHistoryRevealId != request.id else { return }
        guard historyPresentation.consume(request, by: participationIdentity) else {
            historyRevealRequest = nil
            return
        }
        handledHistoryRevealId = request.id
        actionModule.restoreHistorySelection(
            request.selectionState, itemId: request.itemId, sourceHistoryContext: request.sourceHistoryContext)
    }

    var visibleHistoryRevealRequest: TodoHistoryRevealRequest? {
        guard isActive, !requiresReopening, let request = historyRevealRequest, historyPresentation.isCurrent(request),
            historyRevealMatches(request)
        else { return nil }
        return request
    }

    @discardableResult func validateDisplayedDate() -> Bool {
        guard requiresReopening == false else { return false }
        guard isActive, actionModule.commandScope?.isDaily == true else { return true }
        guard Calendar.current.isDate(displayedDate, inSameDayAs: actionModule.currentDate) else {
            requiresReopening = true
            historyRevealRequest = nil
            isFinishingInput = true
            actionModule.finishInputBeforeSuspending()
            isFinishingInput = false
            editorGeneration += 1
            editorEntry = .readOnly
            return false
        }
        return true
    }

    private func rebuildEditorEntry() {
        let generation = editorGeneration
        editorEntry = actionModule.makeEditorEntry { [weak self] in self?.claimCurrentList() ?? false }.validating(
            actions: { [weak self] in
                guard let self, self.editorGeneration == generation, self.isActive else { return false }
                return self.validateDisplayedDate()
            },
            input: { [weak self] in
                guard let self, self.editorGeneration == generation else { return false }
                return self.isFinishingInput || self.validateDisplayedDate()
            })
    }

    private func claimCurrentList() -> Bool {
        if isFinishingInput { return true }
        guard validateDisplayedDate() else { return false }
        guard isActive else {
            actionModule.feedbackPresenter.present(message: "请在当前列表中重试")
            return false
        }
        guard let commandRegistration else {
            actionModule.feedbackPresenter.present(message: "请在当前列表中重试")
            return false
        }
        return commandCoordinator.claim(commandRegistration)
    }
}
