# 构建与发布

要求 macOS 15+、Swift 6+。所有当前命令以 `app/` 为包目录，根目录旧包不参与发行。

```sh
cd app
swift test --cache-path .build/swift-cache --disable-sandbox
bash scripts/build-app.sh --arch arm64 --version 3.0.0
```

`--arch` 支持 `arm64` / `x86_64`，默认当前机器架构；产物 `Confution.app`。`--package-existing <可执行文件>` 可复用构建，但需相邻 `Confution_ConfutionApp.bundle` 资源包及匹配架构。脚本核对 Mach-O、复制资源、设置版本，再 ad-hoc 签名并验证；未公证。

发行构建不生成独立调试符号（`-debug-info-format none`）；调试与测试构建仍保留正常调试信息。

缓存权限受限时，为 Swift 命令添加 `CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"` 和 `SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache"` 环境变量。

## 双架构 DMG

在仓库根目录依次执行：

```sh
bash app/scripts/build-dmg.sh arm64 3.0.0
bash app/scripts/build-dmg.sh x86_64 3.0.0
```

共享 `app/Confution.app` 每次替换，DMG 分别保存在 `app/dist/arm64/` 与 `app/dist/x86_64/`。版本格式为数字 `X.Y.Z`。DMG 内含应用和 Applications 快捷链接，脚本核对架构、版本、签名，执行 `hdiutil verify` 并生成 `.dmg.sha256`。下载后在同目录用 `shasum -a 256 -c <文件>.dmg.sha256` 核对。

第三个参数 `--skip-build` 允许仅封装已构建应用，仍核对架构、版本和签名。交叉构建不能替代另一架构真机运行测试。

## GitHub Actions

根目录 `.github/workflows/macos-release.yml` 在分支更新、PR 和手动运行时测试、构建两个架构并保存 Actions artifacts。仅 ARM64 job 执行单元测试；两个 job 都检查工具链，并构建、校验对应架构的 DMG。PR 只读仓库，不发布 Release。

### 手动触发

工作流已经声明 `workflow_dispatch`。将包含该文件的提交推送到仓库默认分支后，在 GitHub 的 **Actions → Build macOS DMGs → Run workflow** 选择需要构建的分支，填写 `version`（数字 `X.Y.Z`，默认 `3.0.0`），再点击运行。需要仓库写入权限且仓库已启用 Actions；工作流文件仅存在于其他分支时，默认分支上可能不显示手动入口。

手动分支构建会运行 ARM64 单元测试，并按填写的版本生成 ARM64 / x86_64 两份 DMG，可在该次运行的 **Artifacts** 中下载 `macos-arm64` 和 `macos-x86_64`。分支手动构建不创建 Release；发布到 **Assets** 仍使用下述版本标签流程。

也可以在仓库根目录通过 GitHub CLI 手动触发（先完成 `gh auth login`，将 `<分支名>` 替换为实际分支）：

```sh
gh workflow run macos-release.yml --ref <分支名> -f version=3.0.1
```

`version` 仅控制分支手动构建的应用版本和 DMG 文件名；标签构建始终使用标签中的版本。版本不符合数字 `X.Y.Z` 时，打包脚本会拒绝执行。

准备发布后，推送 `vX.Y.Z` 标签；只有两个构建均成功，发布 job 才通过短期 `GITHUB_TOKEN` 创建 Release，将两个 DMG 及校验文件上传到 Assets。同一标签重跑会更新对应附件。仓库需允许 Actions，发布 job 具有 `contents: write` 权限，无需把 PAT 提交到源码。

本地关联和 commit 不触发远端运行；需另行推送。首次 CI、下载和真机安装仍待独立验证。未配置 Developer ID / Apple 公证凭据，不声明完成公证。
