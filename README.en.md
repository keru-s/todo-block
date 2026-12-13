# <img src="docs/images/todo-block-icon.png" width="42" align="center" alt="Four stacked blue tiles form the ToDo Block icon"> ToDo Block

**Break a project into steps. Pick up where you left off tomorrow.**

ToDo Block is a native macOS task manager. Outline your work, plan it by day, or keep undated projects in Long Term. Check off a task in the menu bar and the main window updates, too. Your tasks stay on your Mac.

[Download](#download) · [Demo 1:17](#demo) · [Build](#development) · [简体中文](README.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/todo-block-night.png">
  <img src="docs/images/todo-block-startup.png" alt="The Waterlight window shows a calendar and a photo exhibition checklist. Two of eight tasks are done today, and both tasks were finished yesterday." width="930">
</picture>

## Download

Requires **macOS 15.7 or later**. Check the chip listed under Apple menu → About This Mac, then download the matching disk image from [GitHub Releases](https://github.com/keru-s/todo-block/releases/latest). Open the image and drag `todo block.app` into Applications.

- **Apple silicon** — `Todo-Block-macOS-AppleSilicon.dmg`
- **Intel** — `Todo-Block-macOS-Intel.dmg`

The screenshots and video show the Waterlight interface in this source tree. The latest release may still have the previous design. The app interface is in Simplified Chinese.

<details>
<summary>If macOS cannot verify the developer</summary>

Release builds are signed ad hoc and have not been notarized by Apple. Verify the source and integrity of your download first. If you trust the app, follow [Apple’s guide to opening apps safely](https://support.apple.com/en-us/102445) to use Open Anyway in System Settings → Privacy & Security. If macOS reports damage or malware, stop and leave the app closed.

</details>

## Demo

This 77-second walkthrough follows a photo exhibition checklist. Break down the work, move tasks across months, and carry unfinished work into a new day.

[![Play the Waterlight demo. Four blue tiles float on sunlit water.](docs/media/waterlight-cover.jpg)](docs/media/todo-block-waterlight.mp4?raw=true)

[Video file](docs/media/todo-block-waterlight.mp4) · 1080p · 19.3 MiB

`00:14` Split a task　`00:34` Move across months　`00:38` Carry over　`00:55` Menu bar　`01:07` Import a backup

## Start with one line

Type “Design invitation” and “Add directions” on the same line. Place the cursor between them and press Return. “Add directions” becomes a subtask of “Design invitation.” Drag the six-dot handle on the parent to move the group together.

| Action | Result |
| --- | --- |
| `Return` at the start or end | Insert a sibling above or below |
| `Return` in the middle | Split at the cursor and indent the second half, up to four levels deep |
| `⇧ Return` | Add a line break within the task |
| `Tab` / `⇧ Tab` | Indent or outdent |
| `⌘ ↑` / `⌘ ↓` | Move a task group up or down |
| `⌘ Return` | Toggle completion |
| `⇧` click or long-press and drag | Select a range of tasks |
| `⌘ Z` / `⇧ ⌘ Z` | Undo or redo |

Select several task rows and press `⌘ C` to copy a Markdown checklist with indentation and checkmarks intact. You can also paste a list like this back into the app with `⌘ V`.

```markdown
- [ ] Set up the gallery
  - [ ] Hang the frames
  - [ ] Adjust the lighting
```

## Start a new day

In the schedule, use the arrow next to **+** to choose a mode. Press **+** to apply it. The app remembers your choice and checks the system date when you click, even if the window still shows last month.

<img src="docs/images/today-options.png" width="306" alt="The new-day options with Start blank selected">

- **Carry over unfinished tasks (接续未完成待办)** moves open tasks from the most recent earlier date group. With no weekend groups, Monday picks up from Friday. If completed and unfinished siblings end up on different days, each day keeps the parents needed to make the hierarchy clear.
- **Start blank (空白开始)** creates an empty group for today and leaves earlier lists untouched.

**If today’s group already exists, + only adds a task.** To bring in a few older tasks, drag them into that group.

## Move between dates and months

- **Move a few tasks.** Drag them into the target date group in your list. It can already contain other tasks.
- **Reschedule a group.** Once the group has tasks, click its date heading to choose a day with no tasks.

Click the month in the sidebar or start dragging to reveal the year grid. A dot marks a month with date groups. Here, dropping two December tasks onto November sends them to November 16, the latest date group in that month.

<img src="docs/images/move-across-months.png" width="760" alt="The month grid highlights November as the drop target for two tasks selected in December">

## Long-term plans and daily progress

Keep undated work in Long Term (长期), under Urgent (紧急) or Important (重要). Click the checklist in the top right to hide completed tasks. Its blue background and empty circles indicate that the filter is on. The progress ring still counts the entire group, and unfinished tasks keep their parent context.

In the schedule and Long Term, `Tab` skips hidden tasks. If indenting would put a task under a hidden parent, the app looks up the list for a visible task at the same level. If it finds none, the task stays in place.

<img src="docs/images/long-term.png" width="760" alt="Long Term in dark mode with the filter active. Two urgent tasks are visible and the ring shows one of three complete.">

- **Menu bar** — Click the four stacked tiles to add, edit, or check off tasks for today. The main window’s filter leaves this list unchanged.
- **Appearance** — The moon and sun switch between light and dark. Choose View → Appearance → Follow System (显示 → 外观 → 跟随系统) to use the system setting. The water texture is on by default. Uncheck 显示侧栏水光 in the View menu for a solid sidebar. The choice persists across launches.

<img src="docs/images/menu-bar.png" width="346" alt="Menu bar popover showing two of four tasks complete, with controls to add a task and open the main window">

## Back up and restore

Choose File → Export Backup (导出备份…) to save tasks and date groups as JSON. On another Mac, choose File → Import Backup (导入备份…) and review the preview before confirming the merge. Tasks missing from the backup stay on the receiving Mac.

The summary on the left counts both tasks and date groups. On the right, **采用** marks the version the app will keep. In this example, the app takes the print review task from the backup and keeps the local task about opening hours. In each case, the most recent edit wins. When the timestamps match but the contents differ, the app keeps the local version.

<img src="docs/images/backup-preview.png" width="800" alt="Import preview showing one addition, one update, one local version kept, and 26 unchanged records. Two comparisons highlight the chosen titles.">

<details>
<summary>How to restore the state before an import</summary>

When a recovery point is available, File → 恢复到最近一次导入前… restores every task and group to the state just before the last import. **This also discards additions and edits made since the import.** Export another backup first if you need those changes. The recovery point is single-use and separate from the regular `⌘ Z` history.

</details>

## Development

The app uses only Apple frameworks. Clone the [repository](https://github.com/keru-s/todo-block) and open the project at its root in **Xcode 26**. Select the `todo block` scheme and My Mac, then choose your team in Signing & Capabilities and run with an Apple Development signature.

```bash
open "todo block.xcodeproj"
```

### From a keystroke to local storage

1. **Input.** SwiftUI provides the window, navigation, and menu bar. The schedule, Long Term, and the popover share an [AppKit editor](todo%20block/Views/AppKitEditor/). During text composition, Return stays with the input method to confirm the candidate.
2. **Commands.** The [active list coordinator](todo%20block/Services/ActiveListCommandCoordinator.swift) routes application menu commands to the current list. The toolbar uses the same [action module](todo%20block/Services/TodoListActionModule.swift) to determine which actions are available.
3. **Moves and undo.** The [group move module](todo%20block/Services/TodoParentChildGroupMoveModule.swift) computes placement for a parent and its descendants. The [undo manager](todo%20block/Services/TodoUndoManager.swift) records related changes together, so one undo can reverse a move across months.
4. **Persistence.** The main window and popover share [TodoStore](todo%20block/Services/TodoStore.swift) and a local SwiftData container. The [save routine](todo%20block/Services/TodoStore%2BPersistence.swift) batches writes. On failure it keeps edits in memory, warns the user, and retries.

### Test with sample data

Run these commands from the repository root. Set `TODO_DEV_TEAM` to select a different development team.

```bash
./scripts/run-unit-tests.sh
./scripts/ui-harness/run.sh
```

The first command runs unit tests in the background with an in-memory store. Some tests change the clipboard. The second launches the [standalone UI harness](scripts/ui-harness/README.md) for drag and drop, indentation, date changes, text composition, save failures, and import previews. Relaunch the harness to reset its sample tasks.

[Build and verification notes](AGENTS.md) · [Architecture](docs/agents/architecture.md) · [Domain terms](CONTEXT.md) · [Packaging](PACKAGING.md) · [Release workflow](.github/workflows/objective-c-xcode.yml)

## License

MIT
