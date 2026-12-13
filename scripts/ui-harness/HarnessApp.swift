import AppKit
import SwiftData
import SwiftUI

@main
struct HarnessApp: App {
    private let samples: Samples

    init() {
        do {
            samples = try Samples()
        } catch {
            fatalError("创建内存样例失败 \(error)")
        }
    }

    var body: some Scene {
        Window("ToDo Block · 仅内存样例", id: "ui-harness") {
            HStack(spacing: 0) {
                ContentView()
                Divider()
                HarnessControls(samples: samples)
            }
        }
        .modelContainer(samples.model)
        .defaultSize(width: 1230, height: 700)
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
        .commands {
            TodoDisplayCommands()
            CommandGroup(replacing: .undoRedo) {
                let commands = ActiveListCommandCoordinator.shared
                Button("撤销") { commands.perform(.undo) }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(!commands.availability(of: .undo).allowsAttempt)
                Button("恢复") { commands.perform(.redo) }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!commands.availability(of: .redo).allowsAttempt)
            }
        }
    }
}

private struct HarnessControls: View {
    private static let width: CGFloat = 375
    let samples: Samples
    @State private var panelOpen = false
    @State private var advanced = false
    @State private var status = "重新启动可还原样例"
    @State private var input = InputProbe()
    private var store: TodoStore { .shared }

    private var sampleDate: String {
        let calendar = Calendar.current
        let now = Date.now
        return "\(calendar.component(.month, from: now)) 月 \(calendar.component(.day, from: now)) 日"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("仅内存样例", systemImage: "testtube.2").font(.headline)
                    Text(verbatim: sampleDate)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(panelOpen ? "收起面板" : "打开面板") { presentPanel(!panelOpen) }
                }
                MenuBarView(onOpenMainWindow: { presentPanel(false) })
                    .frame(width: 320, height: 320)
                    .clipShape(.rect(cornerRadius: 12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(.quaternary)
                            .allowsHitTesting(false)
                    }
                    .frame(height: panelOpen ? 320 : 0)
                    .clipped()
                    .allowsHitTesting(panelOpen)
                    .accessibilityHidden(!panelOpen)

                HStack {
                    Button("通知跨日") { advanceDay(notify: true) }
                        .keyboardShortcut("d", modifiers: [.command, .shift])
                        .help("按 ⇧⌘D 在编辑中发送跨日通知")
                    Button("无通知跨日") { advanceDay(notify: false) }
                        .disabled(advanced)
                    Button("模拟唤醒") {
                        advanceDay(notify: false)
                        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
                        status = "已发送唤醒通知"
                    }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                    .help("按 ⇧⌘L 在编辑中跨日并模拟唤醒")
                }
                HStack {
                    Button("模拟保存失败", action: failSave)
                        .disabled(store.hasUnsavedChanges)
                    Button("恢复内存保存", action: recoverSave)
                        .disabled(!store.hasUnsavedChanges)
                }
                HStack {
                    Button("组合输入") { status = input.mark() }
                        .keyboardShortcut("i", modifiers: [.command, .shift])
                        .help("按 ⇧⌘I 在当前待办末尾模拟组词")
                    Button("检查输入") { status = input.inspect() }
                        .help("检查上一次模拟组词的编辑框")
                }
                HStack {
                    Button("浅色") { NSApp.appearance = NSAppearance(named: .aqua) }
                    Button("深色") { NSApp.appearance = NSAppearance(named: .darkAqua) }
                    Button("小窗口") { resize(width: 600 + 1 + Self.width, height: 400) }
                    Button("正常窗口") { resize(width: 1230, height: 700) }
                }

                Menu("导入预览") {
                    ForEach(ImportPreviewSample.allCases, id: \.self) { sample in
                        Button(sample.rawValue) { preview(sample) }
                    }
                }
                .fixedSize()

                Text(status).font(.callout).foregroundStyle(.secondary)
                Divider()
                let original = store.items(for: samples.initialDay)
                Text("最初日期 \(original.count) 项 · 当前日期 \(store.todayItems().count) 项")
                    .font(.headline)
                Text("最初日期的顺序与层级").font(.caption).foregroundStyle(.secondary)
                ForEach(original) { item in
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.indentLevel, format: .number).monospacedDigit().foregroundStyle(.secondary)
                        Text(verbatim: item.title).strikethrough(item.isCompleted)
                    }
                    .padding(.leading, CGFloat(item.indentLevel) * 14)
                }
            }
            .frame(width: 320, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading)
            .padding(.vertical)
        }
        .frame(width: Self.width)
    }

    private func presentPanel(_ open: Bool) {
        panelOpen = open
        NotificationCenter.default.post(
            name: open ? .menuBarPopoverWillShow : .menuBarPopoverDidClose, object: nil
        )
    }

    private func advanceDay(notify: Bool) {
        NSTimeZone.default = samples.nextDayZone
        advanced = true
        if notify {
            NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
        }
        status = notify ? "已发送跨日通知" : "仅切换样例日期"
    }

    private func preview(_ sample: ImportPreviewSample) {
        do {
            let plan = try sample.plan()
            status = "预览样例 · \(sample.rawValue)"
            TodoBackupImportPreviewPresenter.present(plan: plan) {
                status = "已收到确认，未写入数据"
                TodoBackupImportPreviewPresenter.dismiss()
            }
        } catch {
            status = error.localizedDescription
        }
    }

    private func failSave() {
        store.saveAction = { _ in throw SampleError.simulatedSaveFailure }
        _ = store.createItem(title: "检查保存状态", dayDate: .now)
        status = store.flushPendingChangesSync() ? "未能复现保存失败" : "已模拟保存失败"
    }

    private func recoverSave() {
        store.saveAction = nil
        status = store.flushPendingChangesSync() ? "内存写入已恢复" : "仍有未保存的修改"
    }

    private func resize(width: CGFloat, height: CGFloat) {
        let window = NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
        window?.setContentSize(NSSize(width: width, height: height))
    }
}

@MainActor
private final class InputProbe {
    private weak var editor: TodoEditorTextView?

    func mark() -> String {
        guard let target = NSApp.keyWindow?.firstResponder as? TodoEditorTextView,
              target.isEditable, !target.hasMarkedText() else { return "请在可编辑的待办中放置光标并结束当前组词" }
        editor = target
        let caret = NSRange(location: (target.string as NSString).length, length: 0)
        target.setMarkedText("校", selectedRange: NSRange(location: 1, length: 0), replacementRange: caret)
        target.setMarkedText("校对", selectedRange: NSRange(location: 2, length: 0), replacementRange: target.markedRange())
        return inspect()
    }

    func inspect() -> String {
        guard let editor else { return "请在待办中按 ⇧⌘I 模拟组词" }
        let composition = editor.hasMarkedText() ? "正在组词" : "没有组词"
        return "\(composition) · \(editor.isEditable ? "可编辑" : "只读")"
    }
}
