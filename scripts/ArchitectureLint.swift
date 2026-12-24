import Foundation
import SwiftParser
import SwiftSyntax

// 只匹配源码 token，注释、字符串、换行不会改变检查结果。
func findings(_ path: String, source: String) -> [String] {
    let tree = Parser.parse(source: source)
    let tokens = Array(tree.tokens(viewMode: .sourceAccurate))
    let words = tokens.map { token in
        if case .stringSegment = token.tokenKind { return "" }
        return token.text.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
    }
    let positions = SourceLocationConverter(fileName: path, tree: tree)
    var errors: [String] = []
    func check(_ pattern: String, _ message: String, maximum: Int = 0) {
        let sequence = pattern.split(separator: " ").map(String.init)
        var count = 0
        for i in words.indices where words[i] == sequence.first && words[i...].starts(with: sequence) {
            count += 1
            if count > maximum {
                let line = positions.location(for: tokens[i].positionAfterSkippingLeadingTrivia).line
                errors.append("\(path):\(line): error: \(message)")
            }
        }
    }

    if path.hasSuffix("/todo_blockApp.swift") || path.hasSuffix("/MenuBarStatusItemBootstrapView.swift") {
        let name = path.hasSuffix("/todo_blockApp.swift") ? "Window" : "openWindow"
        let targets = tokens.compactMap { token -> String? in
            guard token.text == name,
                  let call = token.parent?.parent?.as(FunctionCallExprSyntax.self),
                  let id = call.arguments.first(where: { $0.label?.text == "id" }) else { return nil }
            return id.expression.trimmedDescription
        }
        if !targets.contains(#""mainWindow""#) {
            errors.append("\(path): 菜单与主窗口的场景标识必须匹配")
        }
    }
    if path.hasSuffix("/SidebarRows.swift") || path.hasSuffix("/SidebarView.swift") {
        for token in tokens where token.text == "Text" {
            guard let call = token.parent?.parent?.as(FunctionCallExprSyntax.self),
                  let argument = call.arguments.first, argument.label?.text != "verbatim",
                  argument.expression.is(StringLiteralExprSyntax.self),
                  argument.expression.tokens(viewMode: .sourceAccurate).contains(where: {
                      $0.text == "year" || $0.text == "yearToShow"
                  }) else { continue }
            errors.append("\(path): 年份直接显示原数字，避免本地化插入千分位")
        }
    }
    if path.hasSuffix("/TodoEditorViewController.swift") {
        for token in tokens where token.text == "itemFrames" && token.parent?.is(DeclReferenceExprSyntax.self) == true {
            guard token.parent?.parent?.is(MemberAccessExprSyntax.self) == true else { continue }
            var node = token.parent
            while let parent = node, !parent.is(FunctionDeclSyntax.self) { node = parent.parent }
            if node?.as(FunctionDeclSyntax.self)?.name.text != "updateDrop" {
                errors.append("\(path): 只在刷新拖动落点时收集行坐标")
            }
        }
    }
    if path.hasSuffix("/SidebarView.swift") {
        for call in tree.tokens(viewMode: .sourceAccurate) where call.text == "SidebarWaterlight" {
            var node = call.parent
            var hidden = false, passive = false
            while let ancestor = node {
                if let fn = ancestor.as(FunctionCallExprSyntax.self),
                   let member = fn.calledExpression.as(MemberAccessExprSyntax.self),
                   let flag = fn.arguments.first?.expression.as(BooleanLiteralExprSyntax.self) {
                    switch member.declName.baseName.text {
                    case "allowsHitTesting": passive = flag.literal.text == "false"
                    case "accessibilityHidden": hidden = flag.literal.text == "true"
                    default: break
                    }
                }
                node = ancestor.parent
            }
            if !passive || !hidden {
                let line = positions.location(for: call.positionAfterSkippingLeadingTrivia).line
                errors.append("\(path):\(line): error: 侧栏装饰不得接收点击或参与辅助功能导航")
            }
        }
    }
    if path.hasPrefix("todo blockTests/") || path.hasPrefix("scripts/benchmarks/") {
        if path != "todo blockTests/TestStore.swift" {
            for pattern in ["ModelConfiguration (", "ModelContainer (", "TodoModelContainerFactory"] {
                check(pattern, "测试使用 TestStore 的内存容器或临时库")
            }
        }
        for pattern in ["NSPasteboard . general", ". post ( tap :", ". postToPid (",
                        "CGWarpMouseCursorPosition (", ". makeKeyAndOrderFront (", ". orderFront (",
                        "NSApp . activate (", ". activate ( ignoringOtherApps :", "XCUIApplication ("] {
            check(pattern, "后台测试不得接管桌面或系统剪贴板")
        }
    } else if path.hasPrefix("todo blockUITests/") {
        for method in ["typeKey", "typeText"] {
            check(". " + method, "用 sendKey 发送物理按键，避免 testmanagerd 重新启用输入法")
        }
        if path != "todo blockUITests/TodoUITestSupport.swift" {
            for pattern in ["XCUIApplication (", "XCUIApplication . init (", ". launchArguments"] {
                check(pattern, "请用 makeIsolatedTodoApp 配置测试实例")
            }
        }
    } else if path.hasPrefix("todo block/Models/") {
        for type in ["SwiftUI", "AppKit", "AppStorage", "UserDefaults", "NSApplication"] {
            check(type, "界面偏好和展示逻辑不能进入数据模型或备份格式")
        }
    } else if path.hasPrefix("todo block/Services/") && path.hasSuffix("Rule.swift") {
        for type in ["TodoStore", "ModelContext", "SelectionManager", "SwiftData"] {
            check(type, "规则只接收快照，由调用方读写存储和选择")
        }
    } else if path.hasPrefix("todo block/Services/") {
        if path.hasSuffix("/TodoUndoManager.swift") {
            for type in ["AppKit", "SwiftUI", "NSWindow", "UndoManager", "NSUndoManager"] {
                check(type, "操作历史只记录和应用状态，展示由列表负责")
            }
        }
        if !path.hasSuffix("/TodoListParticipationModule.swift") {
            check("commandCoordinator . register (", "列表注册由参与模块负责")
        }
    } else {
        for pattern in [". undoManager", ". modelContext .", ". register (", ". modelContainer ( for :",
                        "ModelContainer . init (", "TodoUndoManager (", "UndoManager ("] {
            check(pattern, "视图不得自行写存储、建立历史或注册命令")
        }
        for cache in ["todoItemsCache", "daySectionsCache", "cache (", "uncache (", "replaceItems (", "removeFromIndex ("] {
            check(". " + cache, "视图通过 TodoStore 的查询和操作访问待办")
        }
        if path != "todo block/Views/Shared/TodoPreviewSupport.swift" {
            check("ModelContainer (", "使用共享容器，预览调用 TodoPreviewSupport.bootstrap()")
            check("TodoModelContainerFactory . makeContainer (", "由应用创建容器",
                  maximum: path == "todo block/todo_blockApp.swift" ? 1 : 0)
        }
        for command in ["undo", "redo"] {
            check(". " + command + " (", "撤销和恢复交给当前列表协调器")
        }
        if path.hasSuffix("/MenuBarStatusItemController.swift") {
            check("popover . delegate =", "用 NSPopover 通知转发生命周期，设置代理会阻塞退出")
            check("popover . contentViewController =", "只安装一次弹窗内容", maximum: 1)
        }
    }
    return errors
}

let view = "todo block/Views/Example.swift"
let menu = "todo block/Views/MenuBar/MenuBarStatusItemController.swift"
let test = "todo blockUITests/Example.swift"
for (path, source, expected) in [
    (view, "store /* x */ .todoItemsCache[id] = row\nstore.daySectionsCache.removeAll()", 2),
    ("todo block/Views/MenuBar/MenuBarStatusItemBootstrapView.swift", #"openWindow(id: "missing")"#, 1),
    ("todo block/Views/MenuBar/MenuBarStatusItemBootstrapView.swift", #"openWindow(id: "mainWindow")"#, 0),
    ("todo block/Views/Main/SidebarRows.swift", #"Text("\(year) 年")"#, 1),
    ("todo block/Views/Main/SidebarRows.swift", #"Text(verbatim: "\(year) 年")"#, 0),
    ("todo block/Views/AppKitEditor/TodoEditorViewController.swift", "func draw() { row.itemFrames(in: view) }", 1),
    ("todo block/Views/AppKitEditor/TodoEditorViewController.swift", "func updateDrop() { row.itemFrames(in: view) }", 0),
    (view, "store.cache(item); store.removeFromIndex(item)", 2),
    ("scripts/benchmarks/B.swift", "NSApp.activate()", 1),
    (view, "let container = try ModelContainer(for: Item.self)", 1),
    ("todo block/Views/Main/SidebarView.swift", "SidebarWaterlight().allowsHitTesting(false)", 1),
    ("todo block/Views/Main/SidebarView.swift", "VStack { SidebarWaterlight() }.allowsHitTesting(false).accessibilityHidden(true)", 0),
    (view, "TodoStore.shared.undo()", 1),
    (view, "let other = store; other.redo(); other.modelContext.delete(item)", 2),
    ("todo blockTests/A.swift", "try ModelContainer(for: TodoItem.self)", 1),
    ("todo block/Models/A.swift", "let settings = UserDefaults.standard", 1),
    ("todo block/Services/TodoUndoManager.swift", "import AppKit", 1),
    ("todo blockTests/A.swift", "NSPasteboard.general.clearContents(); event.post(tap: .cghidEventTap)", 2),
    ("todo blockTests/A.swift", "NSApp.activate(); NSLayoutConstraint.activate([])", 1),
    (test, "let app = XCUIApplication()\napp.launchArguments = []", 2),
    (test, "let app = try makeIsolatedTodoApp()", 0),
    (test, "app.typeKey(.tab, modifierFlags: [])\napp.typeText(\"X\")", 2),
    ("todo block/Services/ExampleRule.swift", "let store = TodoStore.shared", 1),
    (menu, "// popover.delegate = self\nlet note = \"popover.delegate = other\"", 0),
    (menu, "popover\n.delegate = self", 1),
    (menu, "popover.contentViewController = x\npopover.contentViewController = y", 1)
] {
    precondition(findings(path, source: source).count == expected, source)
}

var paths = ["todo block/todo_blockApp.swift"]
for directory in ["todo block/Views", "todo block/Services", "todo block/Models", "todo blockTests", "todo blockUITests", "scripts/benchmarks"] {
    let files = try FileManager.default.subpathsOfDirectory(atPath: directory).filter { $0.hasSuffix(".swift") }
    precondition(!files.isEmpty, directory)
    paths += files.map { directory + "/" + $0 }
}
let errors = try paths.sorted().flatMap { try findings($0, source: String(contentsOfFile: $0, encoding: .utf8)) }
for error in errors { print(error) }
if !errors.isEmpty { exit(1) }
print("架构检查通过，已检查 \(paths.count) 个 Swift 文件")

// 防止历史回归表在测试重命名或删除后继续标记为已覆盖。
let records = try String(contentsOfFile: "docs/audit/regressions.tsv", encoding: .utf8)
    .split(separator: "\n").dropFirst()
var revisions = Set<Substring>()
let testNames = try Set(paths.filter { $0.hasPrefix("todo blockTests/") }.flatMap { path in
    let suite = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    let source = try String(contentsOfFile: path, encoding: .utf8)
    return Parser.parse(source: source).tokens(viewMode: .sourceAccurate).compactMap { token -> String? in
        guard let function = token.parent?.as(FunctionDeclSyntax.self), function.name.id == token.id,
              token.text.hasPrefix("test") else { return nil }
        return suite + "/" + token.text
    }
})
for record in records {
    let fields = record.split(separator: "\t")
    guard fields.count == 4, revisions.insert(fields[0]).inserted else {
        print("历史修复记录重复或字段缺失，\(record)")
        exit(1)
    }
    if ["属性", "部分"].contains(fields[2]), !testNames.contains(String(fields[3])) {
        print("历史修复 \(fields[0]) 对应的测试不存在，\(fields[3])")
        exit(1)
    }
}
print("已核对 \(records.count) 条历史记录的测试引用")
