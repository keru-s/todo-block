# <img src="docs/images/todo-block-icon.png" width="42" align="center" alt="四块叠放的蓝色 ToDo Block 图标"> ToDo Block

**把大事拆小，没做完的明天接着做。**

ToDo Block 是一款原生 macOS 待办应用。像写提纲一样拆分任务，把它们按天排好，或先放进「长期」。在菜单栏勾掉一项，主窗口的进度也会更新。待办保存在这台 Mac 上。

[下载](#下载) · [演示 1:17](#演示) · [开发](#开发) · [English](README.en.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/todo-block-night.png">
  <img src="docs/images/todo-block-startup.png" alt="水光主窗口。左侧是月份日历，右侧是摄影展清单。今天的八项待办已完成两项，昨天的两项均已完成。" width="930">
</picture>

## 下载

支持 **macOS 15.7 及以上版本**。到 [GitHub Releases](https://github.com/keru-s/todo-block/releases/latest) 下载与「苹果菜单 → 关于本机」所示芯片对应的镜像，打开后将 `todo block.app` 拖入「应用程序」。

- **Apple 芯片**　`Todo-Block-macOS-AppleSilicon.dmg`
- **Intel 处理器**　`Todo-Block-macOS-Intel.dmg`

本页截图与视频展示当前源码的「水光」界面。下载前请查看对应版本的发布说明，已发布的安装包可能仍使用旧界面。

<details>
<summary>首次打开时，macOS 提示无法验证开发者</summary>

发布包使用临时签名（ad hoc），未经 Apple 公证。请先确认下载来源和文件完整性。确认可信后，可按 [Apple 的安全打开指引](https://support.apple.com/zh-cn/102445)，在「系统设置 → 隐私与安全性」中选择「仍要打开」。如果系统报告文件损坏或包含恶意软件，请停止打开。

</details>

## 演示

这段 1 分 17 秒的演示用一场摄影展的筹备清单，展示如何拆分任务、跨月移动和接续。

[![播放 ToDo Block 水光演示。四块蓝色方块浮在水面上。](docs/media/waterlight-cover.jpg)](docs/media/todo-block-waterlight.mp4?raw=true)

[视频文件](docs/media/todo-block-waterlight.mp4) · 1080p · 19.3 MiB

`00:14` 拆分任务　`00:34` 跨月拖放　`00:38` 接续　`00:55` 菜单栏　`01:07` 导入备份

## 从一行字开始

在「制作邀请函」后面接着写「附上路线图」。把光标移回「函」字后按回车，「附上路线图」就成了子项。拖动父项左边的六点手柄，就能把整组一起移走。

| 操作 | 结果 |
| --- | --- |
| 开头或末尾按 `Return` | 在上方或下方插入同级待办 |
| 文字中间按 `Return` | 将后半句拆到下一行并缩进，最多缩进四级 |
| `⇧ Return` | 在同一条待办里换行 |
| `Tab` / `⇧ Tab` | 增加或减少缩进 |
| `⌘ ↑` / `⌘ ↓` | 向上或向下移动待办组 |
| `⌘ Return` | 切换完成状态 |
| `⇧` 点选 / 长按拖选 | 连续选择多项 |
| `⌘ Z` / `⇧ ⌘ Z` | 撤销或重做 |

选中多行待办按 `⌘ C`，粘贴到支持 Markdown 的笔记里就能保留层级和勾选状态。也可以用 `⌘ V` 把这样的清单粘回应用。

```markdown
- [ ] 布置展厅
  - [ ] 装好画框
  - [ ] 调试灯光
```

## 新的一天，接着做还是留白

点日程右上角 **＋** 旁的箭头选择方式，再点 **＋** 执行。应用会记住选择。即便窗口还停在上个月，加号也按点击时的系统日期处理。

<img src="docs/images/today-options.png" width="306" alt="新建今日分组的选项，当前勾选了空白开始">

- **接续未完成待办**　把上一个日期分组的未完成项移到今天。周末没有分组时，周一可以直接接上周五。如果一组子项只做完了一半，两天都会保留它们的父项。
- **空白开始**　建立空的今日分组，过去的清单原样保留。

**今天已有分组时，点加号只会新增一条待办。** 想补移几条旧任务，可以直接拖动。

## 跨日期和月份整理

- **只移几条**　把待办拖到列表里的目标日期。那天已经有待办也能放进去。
- **整组改期**　分组里有待办时，点日期标题，选一个还没有待办的日子。

点侧栏年月展开十二个月，开始拖动也会自动展开。带圆点的月份已有日期分组。图中将两条待办从 12 月拖到 11 月，松手后它们会落在 11 月最新的日期分组，也就是 11 月 16 日。

<img src="docs/images/move-across-months.png" width="760" alt="侧栏展开三列四行的月份网格，11 月出现蓝色落点边框，12 月清单选中两项">

## 长期计划和今天的进度

暂时没有日期的任务放进「长期」，按「紧急」和「重要」分组。点右上角的清单按钮隐藏完成项，按钮变蓝，图标里的勾变成空圈。进度环仍按全部任务计算，未完成子项的父项也会保留。

在日程和长期中，`Tab` 不会把待办缩进到隐藏项下面。遇到隐藏项时，应用会向上找可见的同级待办作为父项。找不到就保持原位。

<img src="docs/images/long-term.png" width="760" alt="深色长期清单隐藏了完成项。紧急分组还显示两项，完整进度为三项中已完成一项。">

- **菜单栏**　点四块叠放的图标，可以直接添加、编辑和勾选今天的待办。主窗口的筛选不影响这里。
- **外观**　点月亮或太阳切换深浅色，在「显示 → 外观」恢复跟随系统。侧栏底部的水光默认开启，在「显示」中取消「显示侧栏水光」即可换成纯色。下次打开仍会保留选择。

<img src="docs/images/menu-bar.png" width="346" alt="菜单栏弹窗列出今天的四项任务，其中两项已完成，底部可添加待办或打开主窗口">

## 备份与恢复

「文件 → 导出备份…」把待办和日期分组保存为 JSON 文件。换一台 Mac 时，选择「文件 → 导入备份…」，先看预览，再确认合并。备份里没有的本地待办会保留。

左侧摘要统计待办和日期分组。右侧并排比较本地与备份，**「采用」** 标出合并后会保留的版本。图中「核对第二批冲印样张」采用较新的备份，「确认开幕时间」保留较新的本地内容。两边更新时间相同但内容不同时，保留本地。

<img src="docs/images/backup-preview.png" width="800" alt="导入备份预览。新增、更新和保留本地各 1 条，26 条无变化。两组标题对比中，一组采用备份，一组采用本地。">

<details>
<summary>如何回到导入前的状态</summary>

有恢复点时，选「文件 → 恢复到最近一次导入前…」可以还原当时的全部待办和分组。**导入后新增或修改的内容也会丢失。** 如需保留，请先另存一份备份。恢复点使用一次后即移除，和日常的 `⌘ Z` 撤销历史分开管理。

</details>

## 开发

应用只依赖 Apple 框架。克隆[仓库](https://github.com/keru-s/todo-block)后，用 **Xcode 26** 打开根目录下的工程。选择 `todo block` 方案和「我的 Mac」，在 Signing & Capabilities 中选择自己的开发团队，使用 Apple Development 签名运行。

```bash
open "todo block.xcodeproj"
```

### 从键盘输入到本地保存

1. **输入**　SwiftUI 负责主窗口、导航和菜单栏。日程、长期和弹窗共用 [AppKit 编辑器](todo%20block/Views/AppKitEditor/)。输入法组词时，编辑器把回车留给输入法确认候选词。
2. **命令**　[活动列表协调器](todo%20block/Services/ActiveListCommandCoordinator.swift)将应用菜单命令交给当前列表。[列表操作模块](todo%20block/Services/TodoListActionModule.swift)统一判断操作能否执行，工具栏也复用这套逻辑。
3. **移动与撤销**　[父子组移动](todo%20block/Services/TodoParentChildGroupMoveModule.swift)计算整组的目标位置。[撤销管理器](todo%20block/Services/TodoUndoManager.swift)将关联变化记为一次操作，跨月移动后也能整组撤回。
4. **持久化**　主窗口和弹窗共用 [TodoStore](todo%20block/Services/TodoStore.swift) 和本地 SwiftData 容器。[保存流程](todo%20block/Services/TodoStore%2BPersistence.swift)会合并短时间内的写入，失败时保留当前编辑、提示用户并重试。

### 用样例验证改动

在仓库根目录运行。需要指定签名团队时，先设置环境变量 `TODO_DEV_TEAM`。

```bash
./scripts/test.sh
```

默认在后台运行架构检查、逻辑测试和 AppKit 集成测试。测试使用内存库和专用剪贴板。需要手动检查拖放、组词或跨日时，用[独立界面样例](scripts/ui-harness/README.md)。需要真实鼠标和系统面板的用例由 PR 的 Desktop UI 任务在独立 macOS 桌面运行。

[构建与验证约定](docs/agents/dev-machine-setup.md) · [架构说明](docs/agents/architecture.md) · [领域术语](CONTEXT.md) · [打包与分发](PACKAGING.md) · [发布工作流](.github/workflows/objective-c-xcode.yml)

## 许可证

MIT
