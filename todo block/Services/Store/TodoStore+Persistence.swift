import Foundation
import OSLog
import SwiftData

extension TodoStore {
    func scheduleSave() {
        if saveStatus == .saved { saveStatus = .queued }
        scheduleSaveAttempt(after: .milliseconds(300))
    }

    /// 同步落盘当前所有 pending changes。用于必须打破 debounce 的关键路径，
    /// 例如撤销恢复（避免与同 UUID 的 pending delete 撞 unique 约束）。
    @discardableResult func flushPendingChangesSync() -> Bool {
        saveTask?.cancel()
        saveTask = nil
        return saveCurrentChanges()
    }

    @discardableResult func prepareForTermination() -> Bool {
        flushPendingTextEdit()
        return flushPendingChangesSync()
    }

    private func scheduleSaveAttempt(after delay: Duration) {
        let deadline = ContinuousClock.now + delay
        let earlier = deadline < saveDeadline
        saveDeadline = deadline
        if saveTask != nil && !earlier { return }
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while ContinuousClock.now < saveDeadline {
                do { try await Task.sleep(until: saveDeadline, clock: .continuous) } catch { return }
            }
            guard !Task.isCancelled else { return }
            saveTask = nil
            saveCurrentChanges()
        }
    }

    @discardableResult private func saveCurrentChanges() -> Bool {
        guard let modelContext else { return saveStatus != .unsaved }
        guard modelContext.hasChanges else {
            guard saveStatus != .unsaved else { return false }
            markSaveSucceeded()
            return true
        }
        do {
            if let saveAction { try saveAction(modelContext) } else { try modelContext.save() }
            markSaveSucceeded()
            return true
        } catch {
            Self.logger.error("save failed: \(error.localizedDescription, privacy: .public)")
            lastSaveError = error
            saveStatus = .unsaved
            scheduleSaveAttempt(after: saveRetryInterval)
            return false
        }
    }

    private func markSaveSucceeded() {
        pendingDeletionIDs.removeAll()
        lastSaveError = nil
        saveStatus = .saved
    }
}
