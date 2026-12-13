# ToDo Block · macOS

用 Xcode 26 构建，支持 macOS 15.7 及以上版本。项目只用 Apple 框架。应用 target 默认隔离到 MainActor，新代码按 Swift 6 并发安全要求编写。

## 改动边界

- SwiftUI 管主窗口、导航和菜单栏外壳。日程、长期和菜单栏都通过 `TodoEditorRepresentable` 使用同一套 AppKit 编辑器。行内输入、快捷键、选择、拖放和行高在 `todo block/Views/AppKitEditor/` 处理。输入法组词期间用 `hasMarkedText()` 保护未提交的文字。
- 列表通过 `TodoListParticipationModule` 接管命令，应用级命令交给 `ActiveListCommandCoordinator`。界面入口复用 `TodoListActionModule` 的操作和可用条件。改动列表接管、选择、拖放、撤销或存储前先看[架构约定](docs/agents/architecture.md)。
- 主窗口与菜单栏共用 `TodoStore.shared` 和同一个本地 SwiftData 容器。视图不直接写缓存。改模型或备份时核对旧数据的默认值、日期归属、`containerKindRaw` 的历史值和回退行为，用临时库验证往返。预览用 `TodoPreviewSupport.bootstrap()`，避免多个预览重置共享状态。
- 菜单栏弹窗复用同一个 `NSHostingController`，显示中替换会关闭弹窗。用 `NSPopover` 的显示和关闭通知转发生命周期。设置 `popover.delegate` 曾导致 UI 测试退出挂起。

## 按场景验证

**验证写入只用内存样例或临时库，不在用户的真实待办上试操作。** 在仓库根目录运行下列命令。

| 要验证的内容 | 入口和注意事项 |
| --- | --- |
| 逻辑、存储、编辑器回归 | `./scripts/run-unit-tests.sh` 用临时方案让单测宿主在后台使用内存库和测试专用恢复目录，串行运行 `todo blockTests`。开发中可以追加 `测试类/测试方法`。部分用例会改系统剪贴板。 |
| 界面、拖放、组词、跨日、保存失败 | `./scripts/ui-harness/run.sh` 构建并打开独立的 `TodoUIHarness`。确认窗口标有「仅内存样例」，按[操作与预期结果](scripts/ui-harness/README.md)核对。加 `--build-only` 可只编译。 |
| 真实状态栏、弹窗生命周期和系统菜单 | 先确认日常实例已退出，再用 `open "build/Debug/todo block.app" --args -UITestInMemoryStore -UITestRecoveryState none` 启动签名版。核对新进程参数后再操作。待办库和导入恢复目录分别隔离，偏好仍与日常版本共享。 |
| XCUITest | `./scripts/run-ui-tests.sh --keep-input-source 测试类/测试方法`。可用 `todo_blockUITests/testFilteredTabCannotMakeHiddenSecondLevelItemAParent` 回归隐藏后的连续缩进。新用例要隔离内存库和恢复目录。脚本默认临时切换键盘布局，保留原输入源时用该选项。测试可能占用前台键鼠。 |

改动引擎或存储逻辑时补相应 XCTest。每次提交前跑完整单测，通过后再提交。提交说明以中文为主，使用 `feat:`、`fix:`、`refactor:`、`test:`、`docs:` 或 `chore:` 前缀。

## 构建和交付

应用代码改完后构建团队签名的 Debug 版。未签名运行可能绕过沙盒，在容器外生成另一份数据库。下面的命令只构建，不退出正在使用的应用。

```bash
xcodebuild build -project "todo block.xcodeproj" -scheme "todo block" \
  -configuration Debug -destination 'platform=macOS' SYMROOT="$PWD/build" \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" \
  PROVISIONING_PROFILE_SPECIFIER= DEVELOPMENT_TEAM="${TODO_DEV_TEAM:-4727XHULQX}"
```

交付可试用版本时，先确认旧实例已保存并正常退出，再启动 `build/Debug/todo block.app`。日常使用不带测试参数。`./run.sh` 会先请求退出旧实例再构建并打开应用，需核对输出中的 `BUILD SUCCEEDED`，脚本退出码不能证明本次构建成功。

## 按需查阅

- 领域术语和已定决策见[领域文档](docs/agents/domain.md)与 [CONTEXT.md](CONTEXT.md)。整理 GitHub 事项时查[跟踪约定](docs/agents/issue-tracker.md)和[分类标签](docs/agents/triage-labels.md)。
- 签名、权限弹框和 UI 测试启动问题见[开发机配置](docs/agents/dev-machine-setup.md)。排查重复出现的回归可查[历史问题](docs/archive/code-review-2026-05.md)。
- 打包和发布见[打包说明](PACKAGING.md)与[发布工作流](.github/workflows/objective-c-xcode.yml)。检查沙盒和用户所选文件读写权限，缺少后者时导入导出面板可能无法打开。
