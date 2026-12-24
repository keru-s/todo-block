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

    if path.hasPrefix("todo block/") {
        if !path.hasSuffix("/TodoUndoManager.swift") {
            for method in ["applyExistingItemSnapshots", "restoreItems", "deleteItemsForOperationApplication",
                           "applyDaySectionTransitions"] {
                check(". " + method, "历史变更只由操作单元应用")
            }
        }
        if !path.hasSuffix("/TodoTextEditSession.swift") {
            check(". applyTextEdit", "即时文字写入须由输入会话发起")
            check(". recordApplied", "只有连续输入允许延迟登记历史")
        }
        if !path.contains("/Models/") {
            let fields = ["isCompleted", "indentLevel", "sortOrder", "containerKind", "containerKindRaw", "dayDate", "updatedAt", "title"]
            for i in words.indices where i >= 2 && i + 1 < words.count && words[i-1] == "."
                && fields.contains(words[i]) && ["=", "+=", "-="].contains(words[i+1]) {
                if words[i-2] == "self" { continue }
                if words[i] == "title", ["window", "panel"].contains(words[i-2]) { continue }
                var node = tokens[i].parent
                while let parent = node, !parent.is(FunctionDeclSyntax.self) { node = parent.parent }
                let owner = node?.as(FunctionDeclSyntax.self)?.name.text
                if path.hasSuffix("/TodoStore+ItemMutations.swift"), owner == "apply" { continue }
                if path.hasSuffix("/TodoUndoManager.swift"), owner == "applyTextEdit",
                   ["title", "updatedAt"].contains(words[i]) { continue }
                if path.hasSuffix("/TodoStore+UITestSeeding.swift"), words[i] == "title" { continue }
                if path.hasSuffix("/TodoBackupMutationSafety.swift"), owner == "apply" { continue }
                let line = positions.location(for: tokens[i].positionAfterSkippingLeadingTrivia).line
                errors.append("\(path):\(line): error: 通过操作单元修改待办状态")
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
        if !targets.contains(#""mainWindow""#) || (name == "openWindow" && Set(targets).count != 1) {
            errors.append("\(path): 菜单与主窗口的场景标识必须匹配")
        }
    }
    if path.hasPrefix("todo block/Views/Main/") {
        let appearance = ("appearance", "TodoAppearance", "preferenceKey")
        let preferences = [
            "ContentView.swift": [appearance],
            "ListDisplayToolbar.swift": [appearance],
            "MainListEditor.swift": [("showsCompleted", "TodoAppearance", "completedKey")],
            "SidebarWaterlight.swift": [appearance, ("showsWaterlight", "SidebarWaterlight", "preferenceKey"),
                                        ("showsWaterlight", "Self", "preferenceKey")]
        ]
        for (name, owner, key) in preferences[URL(fileURLWithPath: path).lastPathComponent] ?? [] {
            let expected = ["@", "AppStorage", "(", owner, ".", key, ")"]
            let found = words.indices.contains { i in
                guard words[i...].starts(with: expected) else { return false }
                var node = tokens[i].parent
                while let parent = node, !parent.is(VariableDeclSyntax.self) { node = parent.parent }
                return node?.as(VariableDeclSyntax.self)?.bindings.first?.pattern.trimmedDescription == name
            }
            if !found { errors.append("\(path): \(name) 应与其他入口共用 \(owner).\(key)") }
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
            for pattern in ["ModelConfiguration (", "ModelConfiguration . init (",
                            "ModelContainer (", "ModelContainer . init (", "TodoModelContainerFactory"] {
                check(pattern, "测试使用 TestStore 的内存容器或临时库")
            }
        }
        for pattern in ["NSHomeDirectory (", "homeDirectoryForCurrentUser", ". applicationSupportDirectory",
                        ". documentDirectory", ". desktopDirectory", ". downloadsDirectory", "UserDefaults . standard"] {
            check(pattern, "后台测试不能读写个人目录或日常偏好")
        }
        for pattern in ["NSPasteboard . general", ". post ( tap :", ". postToPid (",
                        "CGWarpMouseCursorPosition (", ". makeKeyAndOrderFront (", ". orderFront (",
                        "NSApp . activate (", ". activate ( ignoringOtherApps :", "XCUIApplication ("] {
            check(pattern, "后台测试不得接管桌面或系统剪贴板")
        }
    } else if path.hasPrefix("todo blockUITests/") {
        check("CGEventSource ( stateID : . hidSystemState )", "禁止使用硬件事件源合成测试操作")
        if path != "todo blockUITests/TodoUITestSupport.swift" {
            check(". post ( tap :", "禁止向整个桌面发送测试事件")
            check(". postToPid (", "定向事件必须先验证被测实例")
            for pattern in ["XCUIApplication (", "XCUIApplication . init (", ". launchArguments"] {
                check(pattern, "请用 makeIsolatedTodoApp 配置测试实例")
            }
        } else {
            for token in tokens where ["post", "postToPid"].contains(token.text) {
                var node = token.parent
                while let parent = node, !parent.is(FunctionDeclSyntax.self) { node = parent.parent }
                if node?.as(FunctionDeclSyntax.self)?.name.text != "sendKey" {
                    errors.append("\(path): 按键必须由 sendKey 验证测试进程后投递")
                }
            }
        }
        for method in ["typeKey", "typeText"] {
            check(". " + method, "用 sendKey 发送物理按键，避免 testmanagerd 重新启用输入法")
        }
    } else if path.hasPrefix("todo block/Models/") {
        for type in ["SwiftUI", "AppKit", "AppStorage", "UserDefaults", "NSApplication"] {
            check(type, "界面偏好和展示逻辑不能进入数据模型或备份格式")
        }
    } else if path.hasPrefix("todo block/Services/") && path.hasSuffix("Rule.swift") {
        for token in tokens where token.text == "TodoItem" && token.parent?.is(IdentifierTypeSyntax.self) == true {
            errors.append("\(path): 规则不能接收可写待办，使用值快照")
        }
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
        for cache in ["todoItemsCache", "daySectionsCache", "pendingDeletionIDs", "cache (", "uncache (", "replaceItems (", "removeFromIndex ("] {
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
    (view, "let alias = row; alias /*...*/ .title = newTitle; alias.indentLevel += 1", 2),
    (view, "guard row.title == title else { return }; self.title = title", 0),
    (view, "store.restoreItems(from: []); manager.recordApplied(unit)", 2),
    ("todo block/Services/XRule.swift", "func bad(rows: [TodoItem]) {}", 1),
    ("todo block/Services/XRule.swift", "let limit = TodoItem.maxIndentLevel", 0),
    ("todo block/Services/TodoStore+ItemMutations.swift", "func bad() { row.sortOrder = 0 }", 1),
    (view, "store /* x */ .todoItemsCache[id] = row\nstore.daySectionsCache.removeAll()", 2),
    ("todo block/Views/MenuBar/MenuBarStatusItemBootstrapView.swift", #"openWindow(id: "missing")"#, 1),
    ("todo block/Views/MenuBar/MenuBarStatusItemBootstrapView.swift", #"openWindow(id: "mainWindow")"#, 0),
    ("todo block/Views/Main/SidebarRows.swift", #"Text("\(year) 年")"#, 1),
    ("todo block/Views/Main/SidebarRows.swift", #"Text(verbatim: "\(year) 年")"#, 0),
    ("todo block/Views/Main/MainListEditor.swift", "@AppStorage(TodoAppearance.preferenceKey) var showsCompleted = true", 1),
    ("todo block/Views/Main/MainListEditor.swift", "@AppStorage(TodoAppearance.completedKey) var other = true", 1),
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
    ("todo blockTests/A.swift", "try ModelContainer.init(for: TodoItem.self)", 1),
    ("scripts/benchmarks/A.swift", "ModelConfiguration.init(isStoredInMemoryOnly: false)", 1),
    ("todo blockTests/A.swift", "let store: ModelContainer = try TestStore.memory()", 0),
    ("todo block/Models/A.swift", "let settings = UserDefaults.standard", 1),
    ("todo block/Services/TodoUndoManager.swift", "import AppKit", 1),
    ("todo blockTests/A.swift", "NSPasteboard.general.clearContents(); event.post(tap: .cghidEventTap)", 2),
    ("todo blockTests/A.swift", "let url = URL.applicationSupportDirectory; UserDefaults.standard.set(1, forKey: key)", 2),
    ("todo blockTests/A.swift", "let url = FileManager.default.temporaryDirectory", 0),
    ("todo blockTests/A.swift", "NSApp.activate(); NSLayoutConstraint.activate([])", 1),
    (test, "let app = XCUIApplication()\napp.launchArguments = []", 2),
    (test, "let app = try makeIsolatedTodoApp()", 0),
    (test, "CGEventSource(stateID: .hidSystemState); click.post(tap: .cghidEventTap)", 2),
    ("todo blockUITests/TodoUITestSupport.swift", "func shiftClick() { click.post(tap: .cghidEventTap) }", 1),
    ("todo blockUITests/TodoUITestSupport.swift", "func shiftClick() { click.postToPid(pid) }", 1),
    ("todo blockUITests/TodoUITestSupport.swift", "func sendKey() { down.postToPid(pid) }", 0),
    (test, "app.typeKey(.tab, modifierFlags: [])\napp.typeText(\"X\")", 2),
    ("todo block/Services/ExampleRule.swift", "let store = TodoStore.shared", 1),
    (menu, "// popover.delegate = self\nlet note = \"popover.delegate = other\"", 0),
    (menu, "popover\n.delegate = self", 1),
    (menu, "popover.contentViewController = x\npopover.contentViewController = y", 1)
] {
    precondition(findings(path, source: source).count == expected, source)
}

// 同一约束在不同源码布局、调用位置和调用次数下应给出相同结论。
for gap in ["", " ", "\n", "/* 注释 */"] {
    for owner in ["updateDrop", "layout", "viewDidLoad", "applySnapshot"] {
        let code = "func \(owner)() { section\(gap).itemFrames(\(gap)in: view) }"
        let file = "todo block/Views/AppKitEditor/TodoEditorViewController.swift"
        precondition(findings(file, source: code).isEmpty == (owner == "updateDrop"), code)
    }
    for count in 0...4 {
        for delegate in [false, true] {
            let code = String(repeating: "popover\(gap).contentViewController = host\n", count: count)
                + (delegate ? "popover\(gap).delegate = self" : "")
            precondition(findings(menu, source: code).count == max(0, count - 1) + (delegate ? 1 : 0), code)
        }
    }
    for year in ["year", "yearToShow"] {
        for verbatim in [false, true] {
            let code = "Text(\(gap)\(verbatim ? "verbatim: " : "")\"\\(\(year)) 年\")"
            precondition(findings("todo block/Views/Main/SidebarRows.swift", source: code).isEmpty == verbatim, code)
        }
    }
    for id in ["mainWindow", "main", "MainWindow", ""] {
        let call = "openWindow(\(gap)id: \"\(id)\")"
        for code in [call, "openWindow(id: \"mainWindow\")\n" + call] {
            let file = "todo block/Views/MenuBar/MenuBarStatusItemBootstrapView.swift"
            precondition(findings(file, source: code).isEmpty == (id == "mainWindow"), code)
        }
    }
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


// 检查仓库内的 Markdown 相对链接。历史审计表的路径是当时的文件名。
let repository = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
let relativeLinks = try NSRegularExpression(pattern: #"\]\(([^)\s]+)\)"#)
for directory in [".", "docs", "scripts"] {
    let names = try directory == "." ? FileManager.default.contentsOfDirectory(atPath: directory)
                                      : FileManager.default.subpathsOfDirectory(atPath: directory)
    for name in names where name.hasSuffix(".md") {
        let file = repository.appendingPathComponent(directory).appendingPathComponent(name)
        let source = try String(contentsOf: file, encoding: .utf8) as NSString
        for link in relativeLinks.matches(in: source as String, range: NSRange(location: 0, length: source.length)) {
            let path = source.substring(with: link.range(at: 1))
            guard let target = URL(string: path, relativeTo: file), target.isFileURL else { continue }
            if !FileManager.default.fileExists(atPath: target.path) {
                print("\(name): 引用的文件不存在 \(path)")
                exit(1)
            }
        }
    }
}
