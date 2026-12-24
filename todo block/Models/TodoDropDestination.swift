//
//  TodoDropDestination.swift
//  todo block
//
//  Created by Codex on 2026/2/16.
//

import Foundation

enum TodoDropDestination: Hashable {
    case scheduled(date: Date)
    case longTerm(isUrgent: Bool)

    init(kind: TodoContainerKind, date: Date) {
        switch kind {
        case .scheduled: self = .scheduled(date: Calendar.current.startOfDay(for: date))
        case .longTermUrgent: self = .longTerm(isUrgent: true)
        case .longTermImportant: self = .longTerm(isUrgent: false)
        }
    }

    var normalized: Self {
        switch self {
        case .scheduled(let date):
            .scheduled(date: Calendar.current.startOfDay(for: date))
        case .longTerm(let isUrgent):
            .longTerm(isUrgent: isUrgent)
        }
    }

    var containerKind: TodoContainerKind {
        switch self {
        case .scheduled:
            .scheduled
        case .longTerm(let isUrgent):
            isUrgent ? .longTermUrgent : .longTermImportant
        }
    }
}
