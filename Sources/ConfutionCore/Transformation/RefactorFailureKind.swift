import Foundation

public enum RefactorFailureKind: String, Sendable, Codable {
    case sourceChanged, sourceUnreadable, invalidSource, inputLimit
    case authentication, configuration, rateLimited, server, transport, timedOut
    case truncatedOutput, invalidOutput, outputLimit, aggregateLimit, runtime, unknown, notAttempted
    case protectedSymbolChanged, chunkLimit

    public var message: String {
        switch self {
        case .sourceChanged: "源码与扫描快照不符；未发送，请重新扫描。"
        case .sourceUnreadable: "源码无法安全读取；未发送。"
        case .invalidSource: "源码不是支持的 UTF-8 文本；未发送。"
        case .inputLimit: "源码超过输入上限；未发送。"
        case .authentication: "认证失败；已停止后续文件，请检查凭据和权限。"
        case .configuration: "模型配置无效；已停止后续文件。"
        case .rateLimited: "服务限流；此文件未生成候选。"
        case .server: "服务返回失败状态；此文件未生成候选。"
        case .transport: "连接失败或中断；此文件未生成候选。"
        case .timedOut: "请求或本机执行超时；此文件未生成候选。"
        case .truncatedOutput: "输出未明确完成；不保留部分候选。"
        case .invalidOutput: "输出格式或内容无效；未生成候选。"
        case .outputLimit: "输出超过大小上限；未生成候选。"
        case .aggregateLimit: "候选总大小达到上限；队列不再发送后续文件。"
        case .runtime: "本机运行时或模型不可用；未切换云端。"
        case .unknown: "请求或输出处理失败；未修改文件。"
        case .notAttempted: "队列因前序全局错误停止；未发送此文件。"
        case .protectedSymbolChanged: "候选删除或改名了受保护标识符；未保留候选。"
        case .chunkLimit: "超过分块上限的单个顶层结构或不支持分块的文件类型；此文件未发送。"
        }
    }

    static func classify(_ error: any Error) -> Self {
        if let error = error as? Self { return error }
        switch error {
        case ModelTransportError.httpStatus(let status), ModelTransportError.retryableStatus(let status, _):
            return [401, 403].contains(status) ? .authentication : status == 429 ? .rateLimited : .server
        case ModelTransportError.truncatedStream: return .truncatedOutput
        case ModelTransportError.responseLimit, ModelTransportError.slowConsumer, CandidateError.outputLimit,
             SSEError.limitExceeded, OwnedProcessError.outputLimit: return .outputLimit
        case ProviderError.missingCredential: return .authentication
        case ProviderError.invalidConfiguration, ProviderError.unsupportedSchema, ProviderError.duplicateID: return .configuration
        case ProviderError.invalidResponse, ProviderError.remoteFailure, CandidateError.emptyOutput,
             CandidateError.ambiguousFencing, CandidateError.invalidText, SSEError.invalidUTF8: return .invalidOutput
        case OwnedProcessError.timedOut: return .timedOut
        case is InstalledModelError, is LlamaRuntimeError, is OwnedProcessError: return .runtime
        case let error as URLError: return error.code == .timedOut ? .timedOut : .transport
        default: return .unknown
        }
    }
}

extension RefactorFailureKind: Error {}
