# 开发机上的构建和测试授权

先按[项目验证入口](../../AGENTS.md)运行需要的检查。下面的排查方法适用于新开发机或反复出现授权提示的情况。仅检查界面时，可先用[独立内存样例](../../scripts/ui-harness/README.md)，不需要启动 XCUITest。

## 按现象排查

如果 UI 测试普遍无法建窗或启动超时，先确认桌面已解锁，日常实例已退出。连续重启时也可能出现进程存在但主窗口尚未打开的情况。查看 Xcode 测试日志中的启动参数、窗口查询和重试记录。

| 弹框内容 | 机制 | 影响的场景 |
| --- | --- | --- |
| 调试器/开发者工具授权（要密码） | Developer Mode | 单元测试 |
| 「XCTest is trying to Enable UI Automation. Enter the password…」（要密码） | Authorization Services | UI 测试 |
| 「XX 想要控制这台电脑」（允许/不允许，不要密码） | TCC 辅助功能 | UI 测试 |
| 「允许 testmanagerd 启用微信输入法？」 | 第三方输入法的启用提示 | UI 测试 |
| 「codesign 想要使用钥匙串中的密钥」（要密码） | 开发签名私钥的访问权限 | 签名构建、单测脚本、内存样例和 XCUITest |

## 场景 A：单元测试

运行 `./scripts/run-unit-tests.sh`。脚本用临时 Xcode 方案向后台宿主传入 `-UITestRecoveryState none -UITestInMemoryStore`，分别隔离恢复点和待办库。构建时覆盖 `Config/NoSigning.Debug.xcconfig`，使用开发签名。签名失败时查场景 C。部分用例会改系统剪贴板。

遇到调试器授权弹框时，先查看 **Developer Mode** 和账号组。此前在本机开启开发者模式后，单测不再反复请求调试器授权。

```bash
DevToolsSecurity -status
id -Gn "$(whoami)" | grep -o _developer
```

## 场景 B：UI 测试

遇到 Enable UI Automation 提示时，可用 `/usr/bin/automationmodetool` 查看本机是否要求身份验证。日常开发按系统提示授权即可。无人值守机器的免密策略由设备管理员决定。

遇到控制电脑的提示时，核对请求授权的进程。项目的 XCUITest runner 标识是 `insight.notion-to-doUITests.xctrunner`。在系统设置的「隐私与安全性 → 辅助功能」中检查对应条目。修改测试 target 标识或签名后，系统可能再次询问。

### 第三方输入法提示

当前选中微信输入法等第三方输入法时，测试输入可能触发系统提示。用以下入口运行 XCUITest。它统一处理开发签名和用例筛选，启动前临时选择已启用的系统键盘布局，退出后恢复原输入法。启动前请退出正常使用的 todo block。

```bash
./scripts/run-ui-tests.sh CopyMarkdownFeedbackLoopUITests
./scripts/run-ui-tests.sh BackupMenuUITests/testImportBackupOpensPanelAndCancelKeepsStateUnchanged
```

可传入多个类名或测试方法。无参数会运行整个 UI 测试 target。所有用例均使用 `-UITestInMemoryStore` 和 `-UITestRecoveryState` 隔离待办库与恢复点。启动性能用例衡量空内存库的启动耗时。要保留当前输入法，在类名之前加 `--keep-input-source`。

验证筛选后的层级时，可复用 [filteredOutline](../../todo%20blockUITests/todo_blockUITests.swift)。它通过 `app.launchEnvironment["TODO_UI_TEST_OUTLINE"]` 传入 Markdown 清单，两个空格表示一级缩进，`[x]` 表示已完成。仅 Debug 版在指定内存库并确认容器仅使用内存后加载这份样例，不占用剪贴板或撤销记录。

复制用例从内存库加载测试待办，实际执行多选和 Cmd+C。运行这些用例时会清空并使用系统剪贴板。

## 场景 C：团队签名

在 Xcode 中确认已配置对应团队的 Apple Development 证书和私钥。脚本默认使用项目团队，其他团队通过环境变量 `TODO_DEV_TEAM` 指定。先查可用身份，再用样例验证构建和签名。

```bash
security find-identity -v -p codesigning
./scripts/ui-harness/run.sh --build-only
```

脚本验证应用签名、团队和样例标识后打印应用路径。如果钥匙串询问是否授权，核对请求程序和证书。无需把登录密码写进命令。

## 最终验证

```bash
./scripts/run-unit-tests.sh
./scripts/run-ui-tests.sh --keep-input-source BackupMenuUITests/testImportBackupOpensPanelAndCancelKeepsStateUnchanged
```

查看 Xcode 结果，确认选中的测试确实执行并通过。第二条命令会使用前台键鼠，验证导入面板打开后取消，不选择备份文件。
