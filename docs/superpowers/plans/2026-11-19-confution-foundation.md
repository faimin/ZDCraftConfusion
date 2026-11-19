# Confution Foundation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 交付可启动的原生工作台，能扫描测试项目、持久化任务、预览并安全应用/恢复受控变更，为完整工具链建立可测试基础。

**Architecture:** Swift package 包含独立领域与文件服务模块、SwiftUI 可执行目标和 Swift Testing。actor 协调扫描、journal 与恢复，UI 仅在 MainActor 更新。第一阶段不冒充已经实现 AI 重构、语言语义改写或模型推理。

**Tech Stack:** Swift 6 语言模式、严格并发、macOS 15+、SwiftUI、Observation、Foundation、CryptoKit、Swift Testing；Combine 留给实际事件桥接需要，不为使用而使用。

**Spec:** `docs/superpowers/specs/2026-11-19-confution-functional-design.md`；验收矩阵 `docs/superpowers/specs/2026-11-19-confution-parity-matrix.md`。

## Global Constraints

- 使用 Swift 6+、SwiftUI、Swift Concurrency、适当使用 Combine。
- 最终功能完全对齐、UI 无需像素一致；分阶段交付不缩减最终范围。
- 排除商业授权、激活、收费与试用；功能等价，不要求原生成物格式互通。
- 本地不可用不得自动切云端；不自动上传源码、下载模型或安装运行时。
- 仅对专用测试项目执行自动验证；应用变更前用户必须明确确认范围。
- 不修改工具管理的 craft.json/feed.json/usage.json/log 状态，不复制凭据。
- 当前无 Git 仓库，不自动初始化或提交；每任务以文件清单和测试结果记录检查点。
- shell 命令均使用 rtk；无专用支持时 rtk proxy。

## Review Focus

- 扫描根目录含向外符号链接：必须跳过，不读取根外源码（Task 2）。
- 源文件在扫描后被编辑：应用与恢复都必须报冲突，不覆盖（Task 3）。
- 多文件提交中途失败或进程中断：保留可恢复 journal，不假装事务整体原子（Task 4）。
- 同时启动扫描与取消后重新扫描：旧任务不能覆盖新结果（Task 5）。
- 损坏或未知版本元数据：可诊断且保留原文件，不静默重置（Task 1、4）。

## 文件布局

- `Package.swift`：`ConfutionCore` library、`ConfutionApp` executable、`ConfutionCoreTests`；系统框架优先，无第三方依赖。
- `Sources/ConfutionCore/Project/{ProjectSnapshot,ProjectScanner}.swift`：相对路径、内容摘要与有界扫描。
- `Sources/ConfutionCore/Jobs/{JobRecord,JobStore}.swift`：版本化任务记录与 actor 持久化。
- `Sources/ConfutionCore/Changes/{ChangeSet,ChangeValidator,ChangeJournal,ChangeStore}.swift`：第一阶段仅支持已有文件内容替换，完整新增/移动/删除操作在语言工具阶段扩展。
- `Sources/ConfutionCore/Models/ModelBackend.swift`：后端边界，不提供假推理。
- `Sources/ConfutionApp/{ConfutionApp,WorkbenchModel,WorkbenchView}.swift`：原生应用、状态协调、导航与结果显示。
- `Tests/ConfutionCoreTests/`：临时目录 fixture；不依赖用户真实文件、网络或模型。
- `scripts/build-app.sh`、`README.md`：.app 打包与实际验证命令。

## Task 1: 可构建领域模块与持久任务

**Files:** `Package.swift`、`Jobs/JobRecord.swift`、`Jobs/JobStore.swift`（以上 Sources 路径前缀同文件布局）；`Tests/ConfutionCoreTests/JobStoreTests.swift`。

**Interfaces:** `JobRecord: Codable, Sendable, Identifiable`，含 id、projectRoot、toolID、status、updatedAt；`JobStatus` 为 pending/running/cancelling/cancelled/succeeded/failed。`actor JobStore`：`init(directory: URL)`、`save(_ record: JobRecord) throws`、`load(id: UUID) throws -> JobRecord`；所有外部 actor 调用 await。文件 envelope schemaVersion=1，未知版本报明确错误。

- [ ] 检查 `rtk proxy swift --version`、`rtk proxy xcrun --find swiftc`，记录实际版本；建立最小 Package 和测试目标（这是使测试能运行的基础配置）。
- [ ] 写 `roundTripPreservesStatus`、`unsupportedSchemaPreservesOriginal`、`corruptJSONIsNotOverwritten`：断言往返相等、未知/损坏文件抛错且原字节不变。
- [ ] `rtk proxy swift test --filter JobStoreTests`，确认因未实现目标接口失败，而非环境失败。
- [ ] 实现数据类型及原子 JSON 存储；四空格 Swift 风格，不吞掉解码错误。
- [ ] 同命令 PASS；运行 `rtk proxy swift build`；记录检查点，不提交 Git。

## Task 2: 有界、可取消的项目扫描

**Files:** `Project/ProjectSnapshot.swift`、`Project/ProjectScanner.swift`；`Tests/ConfutionCoreTests/ProjectScannerTests.swift`。

**Interfaces:** `SourceFileSnapshot: Codable, Sendable` 含 relativePath、byteCount、sha256；`ProjectSnapshot: Codable, Sendable` 含 root、files、skippedPaths。`ScanOptions: Sendable` 含 extensions、excludedDirectoryNames、maxFiles、maxFileBytes。`actor ProjectScanner`：`scan(root: URL, options: ScanOptions) async throws -> ProjectSnapshot`。默认扩展 swift/m/mm/h/dart；排除 .git/Pods/build/DerivedData；上限 20,000 文件、每文件 10 MiB，超限显式报错，不当作完整扫描。

- [ ] 写 `excludesDependencies`、`skipsExternalSymlinks`、`unicodeAndSpacePathsRoundTrip`、`oversizedFileIsReported`、`cancelledScanThrowsCancellation`，fixture 全在独立临时根目录；外链指向另一测试目录，断言没有纳入快照。
- [ ] `rtk proxy swift test --filter ProjectScannerTests` 确认 RED。
- [ ] 实现有界迭代、取消检查、稳定排序、CryptoKit SHA256；不跟随符号链接。
- [ ] 同命令 PASS，并运行全部 `rtk proxy swift test`；记录检查点。

## Task 3: 变更预检和单文件安全应用/恢复

**Files:** `Changes/ChangeSet.swift`、`Changes/ChangeValidator.swift`、`Changes/ChangeStore.swift`；`Tests/ConfutionCoreTests/ChangeStoreTests.swift`。

**Interfaces:** `FileReplacement: Codable, Sendable` 含 relativePath、expectedOriginalSHA256、replacement Data；`ChangeSet: Codable, Sendable, Identifiable` 含 id、projectRoot、replacements。`actor ChangeStore`：`init(storageDirectory: URL)`、`apply(_ changeSet: ChangeSet) async throws -> UUID`、`restore(transactionID: UUID) async throws`。调用 apply 意味着上层已确认范围；core 不自行弹框。

- [ ] 写 `appliesAndRestoresExactBytes`、`externalEditBlocksApply`、`externalEditBlocksRestore`、`rejectsTraversalAndSymlink`、`rejectsDuplicatePaths`；断言冲突时源内容未改。
- [ ] `rtk proxy swift test --filter ChangeStoreTests` 确认 RED。
- [ ] 实现全量预检，存原始备份，临时文件原子替换，应用/恢复前校验哈希；所有路径在标准化根目录内且链上无 symlink；拒绝重复和大小写折叠冲突。第一阶段不做目录移动。
- [ ] 同命令 PASS；全文本预览由 UI 消费 original/replacement 字节，不在此阶段实现复杂 Diff 算法。

## Task 4: journal 与中断恢复

**Files:** `Changes/ChangeJournal.swift`、扩展 `Changes/ChangeStore.swift`；`Tests/ConfutionCoreTests/ChangeRecoveryTests.swift`。

**Interfaces:** journal schemaVersion=1，包含 transactionID、root、每文件 original/applied 摘要、备份引用和 pending/applied/restored 状态。`ChangeStore.pendingTransactions() throws -> [UUID]`；沿用 Task 3 restore 接口。为测试注入 `@Sendable (Int) throws -> Void` 文件提交前 hook，默认 no-op；不在产品暴露任意脚本执行。

- [ ] 写 `failureAfterFirstFileIsRecoverable`，hook 在第二文件前抛错；新建 store 后仍能列出事务并恢复原字节。写 `corruptJournalBlocksRestoreWithoutOverwrite`、`restoreIsIdempotent`、`interruptedRestoreResumes`。
- [ ] `rtk proxy swift test --filter ChangeRecoveryTests` 确认 RED。
- [ ] 写入每步前持久化 journal，恢复时协调 journal 状态与实际内容摘要；崩溃后内容处于已知原始/目标哈希才允许继续。遇未知摘要/损坏备份停止并报告。
- [ ] 同命令 PASS，全部测试 PASS；记录不保证多文件整体原子的实际边界。

## Task 5: 原生工作台与真实状态

**Files:** `Models/ModelBackend.swift`、`Sources/ConfutionApp/ConfutionApp.swift`、`WorkbenchModel.swift`、`WorkbenchView.swift`；增加应用状态测试目标或将可测协调逻辑抽到 core 并在 `Tests/ConfutionCoreTests/WorkbenchSessionTests.swift` 测试。

**Interfaces:** `ModelBackend: Sendable`，`listModels() async throws -> [ModelDescriptor]`、`generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error>`；描述/请求/事件类型为 Sendable，模型来源与生成能力分离。本阶段没有网络实现。`@MainActor @Observable WorkbenchModel` 协调选目录、扫描、取消与 generationID，调用 Task 2 接口。

- [ ] 先写 `staleScanCannotReplaceNewResult`、`cancelReturnsToIdle`、`unimplementedToolIsExplicit`：用受控 scanner 测试替身，不靠 sleep；断言取消/旧请求不覆盖新状态，未实现能力不会显示成功。
- [ ] 跑对应测试确认 RED，实现协调逻辑后 PASS。
- [ ] 创建 SwiftUI 工作台：完整工具导航，未实现模块明确标“待实现”；当前可用项目选择、扫描、文件摘要、错误/取消、持久任务与待恢复事务列表。不得加入“开始混淆”的空成功按钮。
- [ ] 应用与恢复流程展示完整路径/修改列表并经确认才调用 ChangeStore；第一阶段不从用户工程生成伪 AI 改写，受控 ChangeSet 只用于测试。
- [ ] `rtk proxy swift build`、全部测试 PASS；实际启动测试目录扫描并检查中文、窗口缩放、键盘导航、取消和错误提示；人工项单独记录。

## Task 6: .app 打包与交接

**Files:** `scripts/build-app.sh`、`README.md`、`docs/validation/foundation.md`、更新 `AGENTS.md` 中实际新增的结构与命令（保留工作流记录约束）。

**Interfaces:** `rtk proxy bash scripts/build-app.sh` 构建 release，将 executable 和必要 Info.plist 放入 `dist/Confution.app`；不自动公证、安装、改全局权限；本地 ad-hoc 签名若使用须明确说明。

- [ ] 为打包脚本添加存在性/执行权限/Info.plist 验证，先运行得到缺产物失败；脚本以自身目录解析项目根，不依赖调用目录。
- [ ] 实现打包；`rtk proxy bash scripts/build-app.sh` PASS；`rtk proxy plutil -lint dist/Confution.app/Contents/Info.plist` PASS。
- [ ] 启动 .app 并验证确实出现原生窗口，不以编译成功代替运行成功。记录环境、测试命令、实际通过项和未实现项。
- [ ] 全部测试、构建、人工验证结果审阅后，第一阶段才标完成。源码分析样本与巨大 Ghidra 数据不包含在 .app。

## 后续独立计划与最终覆盖

本计划仅细化已批准设计的第一阶段，不缩减其余功能。后续按此顺序形成独立、可测试的实施计划，沿用本阶段接口；每份计划必须将下面范围落成精确任务后才实现。

1. **AI 核心计划**：Keychain、自定义/OpenAI兼容/Anthropic/Gemini 适配、SSE、权重/限流、Ollama/LM Studio 查询与生成、提示词/分块/保护、全量/Git增量、Diff确认、失败重试与代码切换。用本地受控服务和专用工程端到端验证；真实凭据缺失分别列未验收。
2. **语言工具计划**：先验证 SwiftSyntax/SourceKit/Clang 与本机工具链，扩展 ChangeSet 新增/移动/删除及恢复，再实现 Swift类/OC-Swift方法/界面引用/Pod/Flutter全部规则、映射导入导出和构建回归；无法可靠改写的文件明确阻塞。
3. **注入与隐写计划**：语言模板与语法边界、比例/复杂度/seed、行为不变验证；确定原工具载体集合，设计自有版本容器、认证加密、容量/分片/完整性、加载器Pod、资源应用/恢复；round-trip与错误密钥/损坏测试。
4. **文件模型与整体验收计划**：实际已安装 GGUF/MLX 的用户授权发现、运行时与分词器验证、推理与进程归属/内存/取消管理；完整矩阵逐项 E2E、文档、.app签名与打包。无真实权重不能标该项通过。

最终完成要求：矩阵中全部开发工具能力实现并有行为测试；无假完成按钮；未通过项不得用阶段完成覆盖。旧文件格式互通不作为验收要求。

## 自检记录

已检查：本阶段六项形成独立可构建交付；接口和路径一致，五项 Review Focus 均有归属测试。设计 §6–8 的业务适配、语言变换、隐写和真实推理由后续独立计划覆盖，本阶段不声称完成。Git 不存在所以用验证检查点代替自动提交。产品代码尚未编写。
