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
