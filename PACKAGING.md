# 打包与分发

发布流程已统一到 GitHub Actions，手动打包仅用于本地验证。

## 正式发布（CI）

```bash
git tag vX.Y.Z && git push origin main vX.Y.Z
```

[发布工作流](.github/workflows/objective-c-xcode.yml)先验证应用，再按芯片打包。签名权限由[产物检查](scripts/verify-signature.sh)验证，缺少用户所选文件的读写权限会导致导入和导出面板无法打开。

## 验证构建

- 本地试用按[团队签名的 Debug 构建步骤](docs/agents/dev-machine-setup.md)操作。要测试写入，使用[独立内存样例](scripts/ui-harness/README.md)。
- 只检查 Release 编译时，参考[工作流](.github/workflows/objective-c-xcode.yml)的 `build` 任务。该任务未签名，产物位于 `build/DerivedData/Build/Products/Release/`。直接运行可能绕过沙盒，在容器外建立另一份数据库。
- 验证两种芯片的 DMG 时，可在 GitHub Actions 中选择**分支**手动运行 Build and Release，在运行记录里下载构建产物。发布步骤只在 `v` 开头的标签上执行。

## 首次打开

发布包使用 ad hoc 签名，未经 Apple 公证。系统提示无法验证开发者时，参阅[下载与首次打开说明](README.md#下载)。
