# 当前应用架构

当前入口为 `app/Package.swift`，macOS 15+、Swift 6 语言模式，无第三方 Swift 包依赖。根目录另一份 Swift 包保留早期 foundation，不参与当前安装包。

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
| 界面状态 | `main.swift`、`Views.swift`、`SettingsViews.swift` 和独立面板；`AppState.swift` 在主 actor 管理任务、选择、候选 |
| 模型接入 | `Services.swift` 请求服务；`Agents.swift`、`AgentWorkspace.swift`、`ManagedSubprocess.swift` 处理 CLI/ACP、隔离工作目录、进程和取消 |
| 规则 | `OriginalProcessingRules.swift`、`SourceChunker.swift`、`RefactorRules.swift` 处理预处理、分块、提示和保护；命名、Pod、注入由独立服务完成 |
| 校验与预览 | `ProjectCompilation.swift` 执行工程构建；`BuildValidationSettings.swift` 控制验证；`CandidateDiff.swift` / `CandidateCodeView.swift` 提供双轴差异预览 |
| 应用与恢复 | 应用前复核原文快照，写入前保存 `.confution-bak`；`FailedRefactorResult.swift` 记录失败输出及清理凭据；`CodeSwitchService.swift` 轮换版本 |
| 配置日志 | `ConfigurationStorage.swift` 把配置及密钥保存到本机钥匙串；测试用内存存储。日志保留有界近期内容，避免无限排版 |

本机进程串行，HTTP 文件请求按配置并发。参数在 `Constants.swift`，证据及未知项在 `MECHANICS.md`。测试使用临时项目和模拟模型，不证明真实账号服务或所有工程可用；部分原版规则来自静态推导，完整运行等价尚未验证，详见[策略手册](../Sources/ConfutionApp/Resources/Original-Obfuscation-Handbook.zh-Hans.md)。
