//
//  TodoBackupImportPreviewView.swift
//  todo block
//
//  Created by Codex on 2026/8/26.
//

import AppKit
import SwiftUI

struct TodoBackupImportPreviewView: View {
    let plan: TodoBackupMergePlan
    let onConfirm: () -> Void
    let onClose: () -> Void

    var body: some View {
        let content = plan.previewContent
        HStack(spacing: 0) {
            BackupSummary(content: content, exportedAt: plan.sourceDocument.exportedAt)
                .frame(width: 180)
                .padding(8)

            VStack(alignment: .leading, spacing: 0) {
                Text("导入备份预览")
                    .font(.title.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(plan.hasDataChanges
                    ? "确认后自动合并。备份中没有的本地记录会保留。"
                    : "没有需要写入的更改，本地数据将保持不变。")
                    .foregroundStyle(TodoDesignTokens.secondaryText)
                    .padding(.top, 6)
                    .padding(.bottom, 20)
                rule

                if content.hasReviewDetails {
                    ScrollView {
                        BackupReviewDetails(content: content)
                            .padding(.vertical, 18)
                            .padding(.trailing, 12)
                    }
                    .padding(.trailing, -12)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: plan.hasDataChanges ? "plus.circle" : "checkmark.circle")
                            .font(.largeTitle)
                            .foregroundStyle(TodoDesignTokens.tint)
                            .accessibilityHidden(true)
                        Text(plan.hasDataChanges ? "仅新增 \(content.additionCount) 条记录" : "无需导入")
                            .font(.title3.weight(.semibold))
                        Text("没有需要额外检查的更新或冲突")
                            .foregroundStyle(TodoDesignTokens.secondaryText)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                rule
                HStack(spacing: 10) {
                    Spacer()
                    Button("取消", action: onClose)
                        .keyboardShortcut(.cancelAction)
                    Button(plan.hasDataChanges ? "确认导入" : "完成", action: onConfirm)
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                }
                .controlSize(.large)
                .padding(.top, 14)
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 16)
        }
        .foregroundStyle(TodoDesignTokens.text)
        .tint(TodoDesignTokens.tint)
        .background(TodoDesignTokens.windowBackground)
        .ignoresSafeArea(.container, edges: .top)
    }

    private var rule: some View {
        Color(nsColor: TodoDesignTokens.rule).frame(height: 1)
    }
}

private struct BackupSummary: View {
    let content: TodoBackupImportPreviewContent
    let exportedAt: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("合并摘要")
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 12)
            summary("新增", symbol: "plus.circle", count: content.additionCount)
            summary("更新", symbol: "arrow.triangle.2.circlepath", count: content.updateCount)
            summary("保留本地", symbol: "internaldrive", count: content.keptLocalCount)
                .help("包含只在本地存在的记录，以及比较后保留本地版本的记录")
            summary("无变化", symbol: "equal.circle", count: content.unchangedCount)

            Color(nsColor: TodoDesignTokens.rule).frame(height: 1).padding(.vertical, 18)
            Text("备份时间")
                .font(.callout)
                .foregroundStyle(TodoDesignTokens.secondaryText)
            Text(exportedAt, format: .dateTime.year().month().day().hour().minute())
                .font(.callout.monospacedDigit())
                .padding(.top, 6)

            SidebarWaterlight()
                .padding(.horizontal, -18)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 18)
        .padding(.top, 50)
        .background(Color(nsColor: TodoDesignTokens.sidebar))
        .clipShape(.rect(cornerRadius: 18))
    }

    private func summary(_ title: String, symbol: String, count: Int) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 20)
                .foregroundStyle(TodoDesignTokens.tint)
                .accessibilityHidden(true)
            Text(title)
            Spacer(minLength: 4)
            Text(count, format: .number).font(.body.monospacedDigit().weight(.semibold))
        }
        .frame(minHeight: 38)
        .accessibilityElement(children: .combine)
    }
}

private struct BackupReviewDetails: View {
    let content: TodoBackupImportPreviewContent

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 22) {
            BackupChangeGroup(title: "更新待办", changes: content.itemUpdates, row: item)
            BackupChangeGroup(title: "保留本地待办", changes: content.itemsKeptLocal, row: item)
            BackupChangeGroup(title: "更新日期分组", changes: content.daySectionUpdates, row: day)
            BackupChangeGroup(title: "保留本地日期分组", changes: content.daySectionsKeptLocal, row: day)
        }
    }

    private func item(_ change: TodoBackupItemChange) -> BackupComparison {
        let title = change.reason == .importedNewer ? change.imported.title : change.local.title
        return BackupComparison(
            title: title.isEmpty ? "（无标题）" : title, reason: change.reason,
            structuralConflict: change.hasStructuralDifference, differences: change.differences
        )
    }

    private func day(_ change: TodoBackupDaySectionChange) -> BackupComparison {
        BackupComparison(
            title: change.imported.date.canonicalString, reason: change.reason,
            structuralConflict: false, differences: change.differences
        )
    }
}

private struct BackupChangeGroup<Change: Identifiable>: View {
    let title: String
    let changes: [Change]
    let row: (Change) -> BackupComparison
    @State private var isExpanded = true

    var body: some View {
        if !changes.isEmpty {
            DisclosureGroup(isExpanded: $isExpanded) {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(changes, content: row)
                }
                .padding(.top, 10)
            } label: {
                HStack(spacing: 8) {
                    Text(title).font(.title3.weight(.semibold))
                    Text(changes.count, format: .number)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(TodoDesignTokens.secondaryText)
                }
            }
        }
    }
}

private struct BackupComparison: View {
    let title: String
    let reason: TodoBackupMergeReason
    let structuralConflict: Bool
    let differences: [TodoBackupFieldDifference]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: title)
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text(reason.displayText)
                    .font(.callout)
                    .foregroundStyle(TodoDesignTokens.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if structuralConflict {
                Label("结构冲突", systemImage: "exclamationmark.triangle")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Color(nsColor: TodoDesignTokens.urgent))
            }

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    field("字段")
                    columnTitle("本地", adopted: reason != .importedNewer)
                    columnTitle("备份", adopted: reason == .importedNewer)
                }
                .background(Color(nsColor: TodoDesignTokens.sidebar))

                ForEach(differences) { difference in
                    Color(nsColor: TodoDesignTokens.rule).frame(height: 1)
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        field(difference.fieldName)
                        value(difference.localValue, in: difference)
                        value(difference.importedValue, in: difference)
                    }
                }
            }
            .clipShape(.rect(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(Color(nsColor: TodoDesignTokens.rule))
                    .allowsHitTesting(false)
            }
        }
    }

    private func field(_ title: String) -> some View {
        Text(title)
            .font(.callout)
            .foregroundStyle(TodoDesignTokens.secondaryText)
            .frame(width: 58, alignment: .leading)
            .padding(.leading, 12)
            .padding(.vertical, 8)
    }

    private func columnTitle(_ title: String, adopted: Bool) -> some View {
        HStack(spacing: 6) {
            Text(title)
            if adopted {
                Label("采用", systemImage: "checkmark")
            }
        }
        .font(.callout.weight(.semibold))
        .foregroundStyle(adopted ? TodoDesignTokens.tint : TodoDesignTokens.secondaryText)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
    }

    private func value(_ raw: String, in difference: TodoBackupFieldDifference) -> some View {
        let text = difference.displayValue(raw)
        let value = Text(verbatim: text)
        return Group {
            if !raw.isEmpty && raw != text {
                value.help(Text(verbatim: raw))
            } else {
                value
            }
        }
        .font(.callout.monospacedDigit())
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .padding(8)
    }
}

extension TodoBackupFieldDifference {
    /// 时间与摘要都使用本地时区。只转换指定字段，标题即使形似时间或容器名也保持原文。
    func displayValue(_ raw: String) -> String {
        guard !raw.isEmpty else { return "（空）" }
        switch fieldName {
        case "创建时间", "更新时间":
            guard let date = try? Date(raw, strategy: .iso8601) else { return raw }
            return date.formatted(date: .numeric, time: .standard)
        case "容器":
            switch TodoContainerKind(rawValue: raw) {
            case .scheduled: return "日程"
            case .longTermUrgent: return "长期 · 紧急"
            case .longTermImportant: return "长期 · 重要"
            case nil: return raw
            }
        default:
            return raw
        }
    }
}

@MainActor
enum TodoBackupImportPreviewPresenter {
    private static var windowController: NSWindowController?

    static func present(
        plan: TodoBackupMergePlan,
        onConfirm: @escaping () -> Void
    ) {
        dismiss()

        let hostingController = NSHostingController(
            rootView: TodoBackupImportPreviewView(
                plan: plan,
                onConfirm: onConfirm,
                onClose: { dismiss() }
            )
        )
        hostingController.sizingOptions = []
        let window = NSWindow(contentViewController: hostingController)
        window.title = "导入备份预览"
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        window.toolbar = NSToolbar(identifier: "BackupPreview")
        window.toolbarStyle = .unified
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = TodoDesignTokens.paper
        window.minSize = NSSize(width: 620, height: 460)
        window.setContentSize(NSSize(width: 800, height: 580))
        window.center()

        let controller = NSWindowController(window: window)
        windowController = controller
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func dismiss() {
        windowController?.close()
        windowController = nil
    }
}
