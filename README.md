# Confution Native

原生 macOS 代码工具工作台。目标是功能等价复刻 Confution 并扩展云端与本机 AI 模型；**目前仅基础阶段，不是完整复刻成品**。

## 环境与运行

- macOS 15+，Apple Silicon 优先；Swift 6+ / Xcode 工具链。
- 无第三方依赖；Swift 6 严格并发、SwiftUI、Observation、actor、CryptoKit、Swift Testing。

```sh
rtk proxy swift test
rtk proxy swift run ConfutionApp
rtk proxy bash scripts/build-app.sh
rtk proxy open dist/Confution.app
```

本地 `.app` 使用 ad-hoc 签名，未公证、未安装到 Applications；不保证其他机器的 Gatekeeper 接受。打包脚本不包含 reference 分析样本。

## 当前真实能力

- 项目目录选择、Swift/OC/Dart 源文件扫描、稳定相对路径、大小与 SHA-256。
- 默认排除 .git/Pods/build/DerivedData，不跟随符号链接；20,000 源文件、每文件 10 MiB、200,000 总目录项上限。
- 可取消扫描、持久化任务、事务恢复列表。
- Core 变更预览/应用/恢复、外部修改冲突检测、备份与 journal、多文件中断恢复；由自动测试验证。
- UI 不提供演示改写。已有事务可确认恢复；业务变更生成和应用界面仍待后续接入。

- Core AI 接入：非敏感服务配置、Keychain 封装、OpenAI兼容/Anthropic/Gemini/Ollama/LM Studio 请求与流式解析、模型发现、取消与有界响应。已用隔离 fixture 与真实 loopback HTTP 测试，尚未用真实凭据/模型验收。
- AI 模型界面提供显式配置、查询与合成提示词验证入口；密钥不回填，端点变更不沿用旧凭据。
- 全量 AI 页面提供扫描文件多选、端点/模型/范围确认后生成候选及原文/候选并排预览。未确认不发送源码。
- Swift 候选可显式调用本机编译器作 parse-only 语法检查（有界私有临时文件、取消/超时、进程数限制）。通过后可审阅当前单文件并再次确认备份应用；不是类型/构建/行为验证，不自动批量应用。其他语言尚不能应用。事务可在任务与恢复中恢复。
- Git 增量页面查询当前工作树变更并复用候选流程；支持嵌套项目、特殊文件名和重命名。暂存生成/指定基准尚待实现；过滤器配置仓库（含 LFS）当前安全阻断，子模块不处理。
- Git 增量提供独立暂存文本预览，按索引对象 ID 读取原始 blob，不拿工作树冒充暂存内容；仅预览，尚未接入暂存候选生成/应用，指定提交基准仍待实现。
- 模型页面新增本机文件只读识别：显式选择 GGUF 或 safetensors/MLX 候选目录，检查有界元数据和缺失配套文件，不下载或修改缓存。文件识别不显示为已验证可生成。
- GGUF 可显式选择可信 llama.cpp CLI 并运行固定合成提示词验证、取消；后端使用离线参数和私有临时提示词。不自动下载或切云端；尚未完成真实模型验收、版本兼容探测、内存预算及源码候选接入，MLX 推理仍待实现。
- 每次 GGUF 生成先做有界帮助参数能力检查，拒绝未声明所需参数的运行时。本机模型/运行时可保存为只读授权书签并显式读取；能力声明不等于真实模型已验证，仍需实际版本/模型联调。
- 全量/工作树增量候选页面可选择已保存 GGUF 配置，单独确认模型、程序和源码范围后本机生成；不走云端或自动应用。文件身份预检不能防御恶意本机竞态。真实 CLI/模型候选联调尚未验收。

待实现：真实云端/本地模型验收、全量/增量重构闭环、Swift/OC/Pod/Flutter 专项变换、注入和隐写。未实现业务导航明确标记待实现，不返回假成功。

## 数据与安全边界

应用数据在 `~/Library/Application Support/ConfutionNative/`。当前 UI 仅在点击查询/验证时联系已保存的端点，生成验证只发送固定合成提示词，不发送项目源码，不自动下载模型。网络后端拒绝重定向；无凭据阻断云端，不自动回退。自动测试只操作隔离目录、合成输入及 loopback 服务，不发送真实源码。备份/journal 属于本机敏感数据，请妥善保管；当前未沙盒化。哈希预检不能防御恶意本机进程在检查与写入之间竞态替换路径，不应在对抗性共享目录使用。

设计、完整功能矩阵与后续路线见 `docs/superpowers/`；实际验证见 `docs/validation/foundation.md` 和 `docs/validation/ai-transport.md`。
