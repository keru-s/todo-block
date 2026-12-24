import AppKit
import Testing
@testable import todo_block

struct BackgroundTestHostTests {
    @Test @MainActor
    func runsWithoutTakingOverTheDesktop() {
        #expect(TodoLaunchMode.current == .backgroundTests)
        #expect(TodoListActionModule.pasteboard.name != .general)
        #expect(NSApp.activationPolicy() == .prohibited)
        #expect(!NSApp.isActive)
        #expect(!NSApp.windows.contains(where: { $0.isVisible }))
    }
}
