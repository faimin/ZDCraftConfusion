# 当前应用架构

当前入口为 `app/Package.swift`，macOS 15+、Swift 6 语言模式，无第三方 Swift 包依赖。根目录另一份 Swift 包保留早期 foundation，不参与当前安装包。

应用的 `@main` 入口位于 `Sources/ConfutionApp/ConfutionApp.swift`；请勿命名为 `main.swift`，该文件名会触发顶层入口模式，与 `@main` 冲突。

```mermaid
flowchart LR
    UI[SwiftUI 工作台与设置] --> State[MainActor AppState]
    State --> Scan[扫描与规则保护]
    Scan --> AI[HTTP / 本机 CLI / ACP / 模型运行器]
    AI --> Validation[输出检查与可选工程构建]
    Validation --> Review[候选与失败结果 Diff]
    Review --> Apply[快照复核与备份写入]
    Apply --> Switch[代码版本切换]
```

| 层次 | 主要代码与职责 |
| --- | --- |
| 界面状态 | `ConfutionApp.swift`、`Views.swift`、`SettingsViews.swift` 和独立面板；`AppState.swift` 在主 actor 管理任务、选择、候选 |
| 模型接入 | `Agents.swift` 请求服务；`ACPTransport.swift`、`AgentWorkspace.swift`、`ManagedSubprocess.swift` 处理 CLI/ACP、隔离工作目录、进程和取消 |
| 规则 | `OriginalProcessingRules.swift`、`SourceChunker.swift`、`RefactorRules.swift` 处理预处理、分块、提示和保护；命名、Pod、注入由独立服务完成 |
| 校验与预览 | `ProjectCompilation.swift` 执行工程构建，`CompilationJournalStore.swift` 持久暂存和启动恢复；`BuildValidationSettings.swift` 控制验证；`CandidateDiff.swift` / `CandidateCodeView.swift` 提供双轴差异预览 |
| 应用与恢复 | `SourceFileOperations.swift`、`StegoFileOperations.swift` 在可取消后台任务执行转换，核对原文并备份；应用前复核候选原文快照，写入前保存 `.confution-bak`；`FailedRefactorResult.swift` 记录失败输出及清理凭据；`CodeSwitchService.swift` 轮换版本 |
| 配置日志 | `ConfigurationStorage.swift` 把配置及密钥保存到本机钥匙串；测试用内存存储。日志保留有界近期内容，避免无限排版 |

本机智能体与 HTTP 文件请求按配置以 1…30 个文件并发，默认 1；每个智能体任务使用独立会话、临时目录及进程。GGUF 保持串行以避免重复加载模型，单文件分块和工程编译验证仍按顺序处理。`AgentPermissions.swift` 在主 actor 管理独立权限请求队列，`AgentPermissionReview.swift` 在工作台展示审批。

参数在 `Constants.swift`，证据及未知项在 `MECHANICS.md`；[权限与并行说明](AGENT-EXECUTION.zh-Hans.md)记录协议能力和限制。测试使用临时项目和模拟模型，不证明真实账号服务或所有工程可用；部分原版规则来自静态推导，完整运行等价尚未验证，详见[策略手册](../Sources/ConfutionApp/Resources/Original-Obfuscation-Handbook.zh-Hans.md)。

`RefactorProgressStore.swift` 按项目、非秘密执行上下文及源文件摘要保存已校验候选，支持跨重启续跑；`RuleFileActions.swift` 提供真实规则文件导入/导出。ACP 输入背压与终止使用独立传输，进程组 TERM→KILL 并确认退出；阻塞读和等待使用专用队列，避免占满全局队列。分词器维护邻接表和最小堆，合并顺序仍受原始词表约束。当前修复及实际测试边界见[修复记录](REVIEW-FIXES.zh-Hans.md)。
