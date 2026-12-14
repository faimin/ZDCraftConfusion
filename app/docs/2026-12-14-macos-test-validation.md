# 2026-12-14 macOS 双架构测试验证

> 此记录对应 `476b368` 之前的本地验证。随后 GitHub CI 在两个架构的根目录合并测试包中失败：本地曾手动签名启动器并分包执行，而工作流没有复制这些条件。后续修复与完整验证见 [CI 测试启动器验证](2026-12-14-ci-test-runner-validation.md)；下文历史运行结果不能作为该次 CI 已通过的证据。

## 修复与回归

三个 CI 失败均可通过延迟 6 秒启动测试进程稳定复现：

- `streamingToolDoesNotRetainDuplicateTranscript` 的 5 秒超时返回 `-2`。
- `concurrentACPClientsKeepInputAndExitWorkersAvailable` 的 5 秒 watchdog 关闭全部客户端，完成数为 0。
- `deniedACPReadRepliesWithErrorInsteadOfBlockingAgent` 的 3 秒 deadline 关闭客户端，权限回复文件未生成。

审查还发现 `acpApprovesOpaquePermissionOptionByKind` 和 `processDrainsPipesWhileWritingLargeInput` 存在同类 5 秒启动预算；加入延迟用例后也先验证失败。

这五个功能测试统一依靠一分钟的 Swift Testing 上限取消任务。ACP 测试在正常返回、抛错和取消时关闭并等待全部客户端，再删除临时目录。并发测试的每个用例仍同时运行 40 个客户端；仅顺序运行其 0 秒和 6 秒启动参数。流式输出测试同时验证 stdout、stderr 回调内容和未保留重复文本。

五组慢启动回归共 10 个参数场景已通过，耗时 7.468 秒。

## 全量结果

本机为 macOS 27.2.1（26B131）、Xcode 27.2（27B52）、Apple Swift 6.4.2。测试全部使用隔离临时目录。

| 架构 | 测试包 | 测试数 | 结果 | 测试耗时 |
| --- | --- | ---: | --- | ---: |
| ARM64 原生 | 根目录 `ConfutionCoreTests` | 338 | 通过 | 576.585 秒 |
| ARM64 原生 | 根目录 `ConfutionAppTests` | 54 | 通过 | 21.827 秒 |
| ARM64 原生 | `app/ConfutionAppTests` | 299 | 通过 | 9.285 秒 |
| x86_64，Rosetta | 根目录 `ConfutionCoreTests` | 338 | 通过 | 551.880 秒 |
| x86_64，Rosetta | 根目录 `ConfutionAppTests` | 54 | 通过 | 23.543 秒 |
| x86_64，Rosetta | `app/ConfutionAppTests` | 299 | 通过 | 11.440 秒 |

每种架构合计 691 个测试全部通过，所有全量运行均以退出码 0 结束。

ARM64 使用以下命令，分别在根目录和 `app/` 中执行：

```sh
rtk proxy swift test --cache-path .build/swift-cache --disable-sandbox
```

## 本地 x86_64 执行方法

本机 Xcode 的 `swiftpm-testing-helper` 仅含 ARM64。使用 SwiftPM 官方 `Sources/swiftpm-testing-helper/Entrypoint.swift` 编译 Intel 启动器，通过 Rosetta 加载实际的 x86_64 测试包；基础包验证前补齐启动器的 ad-hoc 签名。官方源码固定在提交 `232c7e26344962870cb0d19ae8b7399f584c6c32`，文件 SHA-256 为 `457c415f96bc4dad0af9d0c0c125441f9808d1f0390504e5d77b28db5233d734`。

```sh
rtk proxy mkdir -p /tmp/confution-platform-verification
rtk proxy curl -fsSL \
  https://raw.githubusercontent.com/swiftlang/swift-package-manager/232c7e26344962870cb0d19ae8b7399f584c6c32/Sources/swiftpm-testing-helper/Entrypoint.swift \
  -o /tmp/confution-platform-verification/Entrypoint.swift
rtk proxy xcrun swiftc -parse-as-library -target x86_64-apple-macosx15.0 \
  /tmp/confution-platform-verification/Entrypoint.swift \
  -o /tmp/confution-platform-verification/signed-swiftpm-testing-helper-x86_64
rtk proxy codesign --sign - --identifier swiftpm-testing-helper \
  /tmp/confution-platform-verification/signed-swiftpm-testing-helper-x86_64
```

分别在根目录和 `app/` 构建全部测试：

```sh
rtk proxy swift build --build-tests --arch x86_64 \
  --scratch-path .build/verification-x86_64 \
  --cache-path .build/swift-cache --disable-sandbox
```

本机 SwiftBuild 将测试包放在 `.build/verification-x86_64/out/Products/Debug`。下例执行 `ConfutionAppTests`；根目录另外执行同目录下的 `ConfutionCoreTests`：

```sh
rtk proxy env \
  DYLD_FRAMEWORK_PATH=/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/Library/Frameworks \
  DYLD_LIBRARY_PATH=/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib \
  /tmp/confution-platform-verification/signed-swiftpm-testing-helper-x86_64 \
  --test-bundle-path "$PWD/.build/verification-x86_64/out/Products/Debug/ConfutionAppTests.xctest/Contents/MacOS/ConfutionAppTests" \
  --testing-library swift-testing
```

安全作用域书签需要启动器的代码签名。未签名启动器会产生 `Failed to retrieve app-scope key`；补齐签名后相关 9 个测试通过，随后重新执行全量核心包测试。

## CI

工作流改为 ARM64 使用 `macos-15`、x86_64 使用 `macos-15-intel`。测试前断言 `uname -m` 与矩阵架构一致，并以显式 `--arch` 在各自原生 runner 上执行根目录和 `app/` 两个包的全量测试。

工作流已通过 `actionlint` v1.7.12 和 YAML 语法检查，改动已通过 `git diff --check`。本记录中的执行结果来自本地测试，GitHub 原生双 runner 的结果由后续 CI 运行提供。
