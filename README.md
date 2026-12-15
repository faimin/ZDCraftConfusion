# ZDCraftConfusion

Swift 6、SwiftUI 与 Swift Concurrency 构建的 macOS 代码重构工作台。**当前可运行版本位于 `app/`**，提供 AI 候选生成与差异预览、失败文件选择重试、代码版本切换，以及 Swift / Objective-C / Pod 命名、代码注入和数据隐写工具。

支持本机智能体、OpenAI 兼容接口及本机模型运行方式。服务可用性取决于安装、登录、模型和工程环境；已实现策略与未验证边界分别记录在手册中，不声称与原程序完全等价。

## 文档

- [架构与代码导航](app/docs/ARCHITECTURE.zh-Hans.md)
- [安装、模型配置与使用方式](app/docs/USAGE.zh-Hans.md)
- [原版混淆与重构策略手册](app/Sources/ConfutionApp/Resources/Original-Obfuscation-Handbook.zh-Hans.md)
- [规则参数与证据](app/MECHANICS.md) · [机器可读参数](app/mechanics.json)
- [构建、双架构 DMG 与自动发布](app/docs/RELEASING.zh-Hans.md)
- [第三方资源与许可](app/CREDITS.md)

## 本机构建

要求 macOS 15+、Swift 6+（Xcode 或兼容 Command Line Tools）；运行当前工具本身不需要 Xcode 工程。

```sh
cd app
swift test --cache-path .build/swift-cache --disable-sandbox
bash scripts/build-app.sh
open Confution.app
```

在仓库根目录使用与 CI 相同的入口验证两个 Swift 包：

```sh
bash scripts/test-macos.sh arm64
bash scripts/test-macos.sh x86_64
```

此入口为指定架构编译并签名测试启动器，顺序运行全部测试；用例内部的并发测试保持启用。Intel 测试在 Apple Silicon 本机上需要 Rosetta。测试日志保存在两个包各自的 `.build/macos-tests/<架构>/` 中，CI 在失败时也会上传日志。

在仓库根目录分别构建两种 CPU 架构：

```sh
bash app/scripts/build-dmg.sh arm64 3.0.0
bash app/scripts/build-dmg.sh x86_64 3.0.0
```

安装包与 SHA-256 校验文件在 `app/dist/<架构>/`。脚本核对架构、版本、签名并验证 DMG。当前包采用 **ad-hoc 签名，未经过 Apple 公证**。

## GitHub 自动发布

[工作流](.github/workflows/macos-release.yml) 在分支更新、PR 和手动触发时运行 ARM64 单元测试、生成双架构安装包并保存 Actions artifacts。手动打包：进入 **Actions → Build macOS DMGs → Run workflow**，选择分支并填写 `version`（数字 `X.Y.Z`，默认 `3.0.0`）；完成后下载 `macos-arm64` 和 `macos-x86_64` artifacts。推送 `vX.Y.Z` 标签后，两个 DMG 和校验文件自动上传到 GitHub Release 的 **Assets**；两个构建均成功才发布。

```sh
git push -u origin HEAD
git tag v3.0.0
git push origin v3.0.0
```

准备发布时选择新版本标签；本次配置不会自动推送或创建远端 Release。测试运行于 runner 自身架构，两种发行架构分别交叉构建和检查；另一架构运行兼容性需相应设备验证。

## 目录

| 目录 | 内容 |
| --- | --- |
| `app/Sources/ConfutionApp/` | 当前界面、模型接入、重构与文件操作 |
| `app/Tests/ConfutionAppTests/` | 使用隔离项目的回归测试 |
| `app/scripts/`、`app/docs/` | 当前打包、架构、使用及发布文档 |
| `.github/workflows/` | 双架构构建与 Release Assets |
| 根目录 `Sources/`、`Tests/`、`docs/` | 保留的早期 foundation 与历史设计 |

根目录旧 Swift 包和脚本不参与当前发行，当前打包及 CI 明确使用 `app/`。调查样本、原程序、日志、账号配置、密钥、模型权重与构建产物不应提交到 Git。
