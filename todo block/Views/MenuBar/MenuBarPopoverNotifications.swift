//
//  MenuBarPopoverNotifications.swift
//  todo block
//

import Foundation

extension Notification.Name {
    nonisolated static let menuBarPopoverWillShow = Notification.Name("MenuBarPopoverWillShow")
    nonisolated static let menuBarPopoverDidClose = Notification.Name("MenuBarPopoverDidClose")
}
