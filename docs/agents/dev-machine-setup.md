# 开发机上的构建和测试授权

## 选择验证入口

在项目根目录运行 `./scripts/test.sh`，可追加类名或 `类名/方法名`。默认方案 `todo block` 只运行后台测试，使用内存库、专用恢复目录和独立剪贴板。需要前台手工验证拖放、组词、跨日和保存失败时用[独立内存样例](../../scripts/ui-harness/README.md)。

只编译和校验签名用 `./scripts/build-debug.sh`。`./run.sh` 会请求旧实例退出，再构建并打开日常版本。未签名版本可能在沙盒外生成另一份数据库。

手动验收真实状态栏和系统菜单时，先确认日常实例已保存退出，再单独启动测试实例。核对新进程带有下列参数后再操作。偏好仍与日常版本共享。

```bash
./scripts/build-debug.sh && open "build/Debug/todo block.app" --args -UITestInMemoryStore -UITestRecoveryState none
ps -ax -o pid,command | grep '[M]acOS/todo block'
```

## 按现象排查

如果 UI 测试普遍无法建窗或启动超时，先确认桌面已解锁，日常实例已退出。连续重启时也可能出现进程存在但主窗口尚未打开的情况。查看 Xcode 测试日志中的启动参数、窗口查询和重试记录。

| 弹框内容 | 机制 | 影响的场景 |
| --- | --- | --- |
| 调试器/开发者工具授权（要密码） | Developer Mode | 单元测试 |
| 「XCTest is trying to Enable UI Automation. Enter the password…」（要密码） | Authorization Services | UI 测试 |
| 「XX 想要控制这台电脑」（允许/不允许，不要密码） | TCC 辅助功能 | UI 测试 |
| 「允许 testmanagerd 启用微信输入法？」 | 曾伴随 UI 键盘合成出现 | 检查实际启动的测试目标和手势日志 |
| 「codesign 想要使用钥匙串中的密钥」（要密码） | 开发签名私钥的访问权限 | 签名构建、单测脚本、内存样例和 XCUITest |

## 场景 A：单元测试

遇到调试器授权弹框时，先查看 **Developer Mode** 和账号组。此前在本机开启开发者模式后，单测不再反复请求调试器授权。

```bash
DevToolsSecurity -status
id -Gn "$(whoami)" | grep -o _developer
```

## 场景 B：UI 测试

遇到 Enable UI Automation 提示时，可用 `/usr/bin/automationmodetool` 查看本机是否要求身份验证。后台测试无需 UI 自动化授权。

遇到控制电脑的提示时，核对请求授权的进程。项目的 XCUITest runner 标识是 `insight.notion-to-doUITests.xctrunner`。在系统设置的「隐私与安全性 → 辅助功能」中检查对应条目。修改测试 target 标识或签名后，系统可能再次询问。

### 键盘与测试数据

PR 和手动触发的工作流单独运行 `Desktop UI`。该方案会控制前台键鼠，仅在独立的 macOS 桌面使用。命令行参数只确认环境，不能创建虚拟机。测试进程通过 [sendKey](../../todo%20blockUITests/TodoUITestSupport.swift) 向被测实例发送按键，不更改系统输入源。若看到 testmanagerd 申请启用输入法，请确认执行的是当前构建的测试，检查是否还有其他测试在用 XCTest 合成键盘输入。

```bash
./scripts/run-ui-tests.sh --dedicated-desktop CopyMarkdownFeedbackLoopUITests
./scripts/run-ui-tests.sh --dedicated-desktop BackupMenuUITests/testImportBackupOpensPanelAndCancelKeepsStateUnchanged
```

可传入多个类名或测试方法。只传 `--dedicated-desktop` 会运行整个 UI 测试目标。所有用例均使用 `-UITestInMemoryStore` 和 `-UITestRecoveryState` 隔离待办库与恢复点。启动性能用例衡量空内存库的启动耗时。

验证待办层级时，可复用 [seededOutline](../../todo%20blockUITests/todo_blockUITests.swift)。它通过 `app.launchEnvironment["TODO_UI_TEST_OUTLINE"]` 传入 Markdown 清单，两个空格表示一级缩进，`[x]` 表示已完成。仅 Debug 版在指定内存库并确认容器仅使用内存后加载这份样例，不占用剪贴板或撤销记录。

复制用例从内存库加载测试待办，实际执行多选和 Cmd+C。运行这些用例时会清空并使用系统剪贴板。

## 场景 C：团队签名

在 Xcode 中确认已配置对应团队的 Apple Development 证书和私钥。脚本默认使用项目团队，其他团队通过环境变量 `TODO_DEV_TEAM` 指定。先查可用身份，再用样例验证构建和签名。

```bash
security find-identity -v -p codesigning
./scripts/ui-harness/run.sh --build-only
```

脚本验证应用签名、团队和样例标识后打印应用路径。如果钥匙串询问是否授权，核对请求程序和证书。无需把登录密码写进命令。
