# 2026-12-14 CI 测试启动器验证

## 附件中的失败

检查 `logs_133101022791.zip` 的两个完整 job 日志：

- Intel：根目录 392 个测试、93 个 suite，17 个 issue，退出码 1。
- ARM64：同一根目录测试包，20 个 issue，退出码 1。
- 两边都未执行到 `app/` 包的测试，也未开始构建 DMG。
- Intel 的 8 个 issue 均为安全作用域书签创建失败：`Failed to retrieve app-scope key`。其余失败集中在 Git、编译器及子进程的时间预算上；ARM64 还出现 `invalidSyntax` 和错误类型不符。语法校验超时也会被上层映射为 `invalidSyntax`，但附件没有记录这些调用的底层校验状态，不能声称每一项都已单独确诊。

之前本地使用签名后的启动器，并分别执行核心和 UI 测试包；工作流使用工具链自带启动器，将根目录两个 target 的测试放入同一进程并默认并发运行。这两个条件没有在上次验证中对齐。

## 复现和修复

在相同 Intel 测试二进制上，未签名的启动器执行书签相关 9 个测试，其中 8 个失败，错误与附件一致。签名启动器执行同一批测试后全部通过。没有更改生产书签选项或降低权限校验。

原工作流的根目录合并测试命令在本机一次全量运行通过 392 个测试，耗时 582.173 秒。因此不能把附件中全部超时声称为已在本机稳定复现：本机与托管 runner 的 CPU、工具链和调度负载不同。此次同时消除已复现的签名问题，并显式限制测试之间的并发，使 CI 不再依赖本机的资源余量。

新增 `scripts/test-macos.sh`，本地与工作流共用：

1. 为指定架构编译项目自己的最小测试启动器，使用固定标识进行 ad-hoc 签名并验证签名。
2. 构建根目录和 `app/` 两个包的全部测试，发现当前构建系统实际生成的测试包，逐个核对架构。
3. 显式使用 Swift Testing 的 `--no-parallel`，避免独立测试中的编译器、Git 仓库构造及同步工作挤占其他用例的子进程期限。每个用例内部的 task group 和 40 客户端并发回归保持启用。
4. 保留测试库退出码；缺失测试包、加载失败和缺失入口均返回失败。测试输出保存到两个包的 `.build/macos-tests/<架构>/`，工作流总是上传这些日志。

没有跳过测试或增加产品超时。启动器另有 3 个行为测试，检查完整参数传递、失败退出码、缺失文件和缺失入口的处理。

首轮 ARM64 全量运行中，根目录 392 个测试通过，`app/` 的 `tokenizerCancelsDuringLargeLexicalPiece` 失败：单协作线程被同步分词计算占用，测试用于发出取消信号的 `Task.sleep` 无法恢复；计算完成后才执行取消，因而没有抛出取消错误。这是此次严格线程池验证发现的另一个测试调度缺陷。

该测试改为先发布任务句柄，再由计算任务启动独立 Dispatch 定时回调发出取消。保留“必须抛取消错误”的功能断言和可选 2 秒延迟阈值，计时从实际发出取消信号开始。生产分词器及现有内部检查点测试保持原样。修复后的聚焦测试在严格线程池和显式延迟校验都启用时通过：ARM64 耗时 0.650 秒，x86_64 耗时 1.432 秒；随后完成两种架构的 `app/` 全量验证。

## 验证

本地为 Apple Silicon、macOS 27.2.1、Xcode 27.2、Apple Swift 6.4.2。Intel 测试通过 Rosetta 执行真实 x86_64 二进制；GitHub 日志的 Xcode 为 26.3、Swift 为 6.2.4。

ARM64 使用 `SWIFT_BUILD_SYSTEM=native` 对齐附件中的 SwiftPM 合并测试包结构；Intel 使用本机默认 SwiftBuild，覆盖按 target 生成测试包的另一种布局。两边都设置 `LIBDISPATCH_COOPERATIVE_POOL_STRICT=1` 检查有限协作线程条件下的执行。测试包本身全部从当前源码构建：

```sh
rtk proxy env LIBDISPATCH_COOPERATIVE_POOL_STRICT=1 SWIFT_BUILD_SYSTEM=native \
  bash scripts/test-macos.sh arm64
rtk proxy env LIBDISPATCH_COOPERATIVE_POOL_STRICT=1 \
  bash scripts/test-macos.sh x86_64
```

停止修改执行中的脚本后，重新从完整入口运行两个架构。最终结果如下，两条完整命令均以退出码 0 结束，日志中没有 Swift Testing issue 或 shell 错误：

| 架构 | 测试包 | 测试数 | 结果 | 测试耗时 |
| --- | --- | ---: | --- | ---: |
| ARM64 原生 | 根目录合并包 | 392 | 通过 | 624.448 秒 |
| ARM64 原生 | `app/ConfutionAppTests` | 299 | 通过 | 171.665 秒 |
| x86_64，Rosetta | 根目录 `ConfutionAppTests` | 54 | 通过 | 28.716 秒 |
| x86_64，Rosetta | 根目录 `ConfutionCoreTests` | 338 | 通过 | 617.366 秒 |
| x86_64，Rosetta | `app/ConfutionAppTests` | 299 | 通过 | 171.845 秒 |

每种架构共 691 个项目测试全部通过；启动器的 3 个行为测试也在每种架构上全部通过。最终完整入口日志分别为 `/tmp/confution-ci-arm64-final.log` 和 `/tmp/confution-ci-x86_64-final.log`，各测试包的日志同时保存在两个包各自的 `.build/macos-tests/<架构>/` 下。

工作流通过 actionlint v1.7.12 校验，脚本通过 `bash -n`，改动通过 `git diff --check`。远端 GitHub 原生双 runner 尚未运行此修改，不能将本地 Rosetta 结果表述为原生 Intel CI 已通过。
