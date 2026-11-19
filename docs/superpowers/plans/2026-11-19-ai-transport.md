# AI Transport Implementation Plan

> Use executing-plans inline with TDD, as selected by user. No new product scope beyond approved functional design.

**Goal:** 建立真实 AI 接入所需的有界 SSE 解析和协议边界；不把解析器完成当成模型已接通。
**Spec:** `docs/superpowers/specs/2026-11-19-confution-functional-design.md` §6、§8。

## Task 1: 有界 SSE 字节解析
- Files: `Sources/ConfutionCore/Models/SSEDecoder.swift`, `Tests/ConfutionCoreTests/SSEDecoderTests.swift`。
- Interface: `struct SSEEvent: Sendable, Equatable { event: String?, data: String }`; `struct SSEDecoder`，`init(maxEventBytes: Int = 1_048_576)`，`mutating append(_ data: Data) throws -> [SSEEvent]`，`mutating finish() throws -> [SSEEvent]`。
- [ ] 测试先行：跨 UTF8/CRLF 分片、多 data 行、注释/未知字段、最后事件无换行、超限（含无换行恶意输入）、无效 UTF8。
- [ ] RED，增量解析字节并按完整行解码；支持 LF/CRLF/CR，空行分发、无 data 不分发；忽略注释和非data/event字段。缓冲每行及事件均有上限，拒绝无效 UTF8。
- [x] 全套测试 GREEN：35/35（6 项 SSE）；独立提交。

## 后续任务边界
2. Provider 配置与 Keychain：只存非敏感配置，凭据引用和访问单独测试。
3. URLSession 请求适配 OpenAI兼容/Anthropic/Gemini 与错误/取消/SSE事件转换，受控本地服务验证。
4. Ollama/LM Studio 查询与生成、不自动改缓存/下载、不自动切云端。
5. 接入原生设置与连接状态，凭据用户提供后再真实验证。

后续任务需细化接口和测试后执行；本计划当前 Task 1 可独立测试，未实现部分不标完成。执行方式沿用当前会话，不重复要求用户选择。

## Task 2: 服务配置与凭据边界
Files: `Models/ProviderConfiguration.swift`, `Models/ProviderStore.swift`, `Models/CredentialStore.swift`（均在 `Sources/ConfutionCore/`）；测试 `ProviderStoreTests.swift`、`CredentialStoreTests.swift`。
Interfaces: `ProviderConfiguration` Codable/Sendable/Identifiable，包含 UUID、名称、协议、baseURL、modelID；Keychain account 由 UUID 派生，不保存令牌。`ProviderStore(file:)` actor 的 `load()`/`save(_:)` 使用版本化 envelope。`CredentialStore` async read/set/delete，`KeychainCredentialStore` actor 为真实实现。
- [ ] RED：持久化 round-trip、损坏/未来版本拒绝覆盖、重复 UUID、远端明文 HTTP、URL 内认证/查询/fragment 均拒绝；仅 loopback 允许 HTTP。
- [ ] GREEN：校验全部配置后原子保存；缺失返回空列表；拒绝坏文件覆盖。Keychain 查询使用固定应用 service、UUID account，错误仅含 OSStatus；不搜索其他应用凭据。
- [ ] 凭据测试只验证查询边界与系统状态映射，不自动写用户登录钥匙串；真实 Keychain 联调列为未验证。
- [x] `rtk proxy swift test` 全绿，commit `feat(ai): persist providers without secrets`（58fe173）。

## Task 3: 纯协议请求与响应适配
Files: `Models/AIWireProtocol.swift` 与 `Tests/ConfutionCoreTests/AIWireProtocolTests.swift`。
Interfaces: `AIWireProtocol.generationRequest(provider:request:credential:) throws -> URLRequest`、`decode(event:kind:) throws -> [GenerationEvent]`；支持 OpenAI兼容、Anthropic、Gemini、Ollama（原生 NDJSON）和 LM Studio（OpenAI兼容）。
- [ ] RED：五协议端点、认证位置、system/input/model/stream 内容；空凭据云端阻断；无效 JSON、错误事件拒绝；合法文本与终止事件按协议区分，不把截断 EOF 当成功。
- [ ] GREEN：使用 JSONSerialization 和 URLComponents 构造请求，Gemini key 放 header 不放 URL；不记录密钥/响应正文。
- [x] `rtk proxy swift test` 全绿，独立 commit（cdea65c）。

## Task 4: 可取消有界 URLSession 后端
Files: `Models/HTTPModelBackend.swift`、对应测试。
Interfaces: 实现 `ModelBackend`，URLSession ephemeral、禁止 redirect、限定模型列表与输出大小、消费者终止取消生产任务，协议完成才产生 finished；Ollama NDJSON 使用有界行缓冲。
- [ ] RED/GREEN：受控 HTTP fixture 验证模型列表、分片响应、HTTP错误、截断、取消和限额；无凭据不联系云端。
- [x] 全套 51 项测试与打包，记录 URLProtocol 与真实 loopback fixture 验证而非真实云端推理，独立 commit（4da0a9e）。

## 执行裁定与 Review Focus
用户要求在当前文件夹连续执行并保留 Git 记录，沿用现有 feature 分支，不另建目录或等待流程确认。
任务 2 的配置被 3/4 消费；SSEEvent 被 3/4 消费，名称与当前接口一致。
重点：端点凭据泄漏/重定向、未来 schema、异常大无换行输入、错误或截断流冒充成功、取消后仍发送请求。对应测试归属上述任务；后续 UI 和调度仍不计完成。

## Task 5: 原生配置与显式连接
Files: Core `Models/ProviderManager.swift`，App `ProviderSettingsView.swift`，对应 manager 测试。
Interface: `ProviderManager` actor，注入 `ProviderStore` 和 `any CredentialStore`，提供 load/save/credential replacement；配置编辑不允许把旧端点凭据静默用于新端点。UI 使用独立 Observable model，列表与表单，密钥只写 SecureField、不回填，空字段保留已有凭据。
- [ ] RED：新增与重启、空密钥保留、端点更改清除旧凭据、Keychain 失败不得继续保存配置。
- [ ] GREEN：配置校验先行；更新使用相同 UUID，改变端点/协议必须先删除旧凭据。错误 UI 仅显示分类文案，不显示底层 URL/响应/令牌。
- [ ] 显式按钮查询模型（不生成）；另一个带说明的按钮仅发送固定合成提示词验证生成；可取消、限额，取消或配置变化使旧结果失效。任何扫描源码不进入请求。
- [ ] 测试、构建、独立审阅和 commit。真实凭据不自动读写、不自动联系已有服务。
