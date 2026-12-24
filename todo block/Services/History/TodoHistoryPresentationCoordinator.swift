import Foundation

enum TodoListParticipationIdentity: Hashable {
    case mainWindow, longTerm, menuBar
    case ephemeral(UUID)
}

struct TodoHistoryRevealRequest: Equatable {
    let id: UUID
    let destination: SidebarDestination
    let resultDestination: TodoDropDestination
    let itemId: UUID?
    let selectionState: TodoSelectionState?
    let sourceHistoryContext: TodoSelectionHistoryContext?
}

@MainActor final class TodoHistoryPresentationObservation {
    let id = UUID()
    fileprivate var didChange: (@MainActor () -> Void)?

    fileprivate init(didChange: @escaping @MainActor () -> Void) { self.didChange = didChange }

    fileprivate func invalidate() { didChange = nil }
}

private final class TodoHistoryPresentationObservationBox {
    weak var observation: TodoHistoryPresentationObservation?

    init(observation: TodoHistoryPresentationObservation) { self.observation = observation }
}

@MainActor @Observable final class TodoHistoryPresentationCoordinator {
    static let shared = TodoHistoryPresentationCoordinator()

    private(set) var revealRequest: TodoHistoryRevealRequest?
    private var handledParticipationIdentities: [UUID: Set<TodoListParticipationIdentity>] = [:]
    @ObservationIgnored private var revealObservations: [UUID: TodoHistoryPresentationObservationBox] = [:]

    private init() {}

    func present(_ result: TodoHistoryApplicationResult) {
        let sidebarDestination = Self.sidebarDestination(for: result.destination)
        let request = TodoHistoryRevealRequest(
            id: UUID(), destination: sidebarDestination, resultDestination: result.destination.normalized, itemId: result.itemId,
            selectionState: result.sourceSelectionState, sourceHistoryContext: result.sourceHistoryContext)
        revealRequest = request
        handledParticipationIdentities = [request.id: []]
        notifyRevealRequestDidChange()
    }

    func observeRevealRequests(_ didChange: @escaping @MainActor () -> Void) -> TodoHistoryPresentationObservation {
        let observation = TodoHistoryPresentationObservation(didChange: didChange)
        revealObservations[observation.id] = TodoHistoryPresentationObservationBox(observation: observation)
        return observation
    }

    func consume(_ request: TodoHistoryRevealRequest, by participationIdentity: TodoListParticipationIdentity) -> Bool {
        guard let revealRequest, revealRequest.id == request.id else { return false }
        var handledIdentities = handledParticipationIdentities[request.id] ?? []
        let wasInserted = handledIdentities.insert(participationIdentity).inserted
        handledParticipationIdentities[request.id] = handledIdentities
        return wasInserted
    }

    func isCurrent(_ request: TodoHistoryRevealRequest) -> Bool { revealRequest?.id == request.id }

    func resetForTesting() {
        for box in revealObservations.values { box.observation?.invalidate() }
        revealObservations.removeAll()
        revealRequest = nil
        handledParticipationIdentities.removeAll()
    }

    private func notifyRevealRequestDidChange() {
        revealObservations = revealObservations.compactMapValues { box in box.observation == nil ? nil : box }
        let observations = revealObservations.values.compactMap(\.observation)
        for observation in observations { observation.didChange?() }
    }

    private static func sidebarDestination(for destination: TodoDropDestination) -> SidebarDestination {
        switch destination.normalized {
        case .scheduled(let date):
            let components = Calendar.current.dateComponents([.year, .month], from: date)
            return .month(
                year: components.year ?? Calendar.current.component(.year, from: date),
                month: components.month ?? Calendar.current.component(.month, from: date))
        case .longTerm: return .longTerm
        }
    }
}
