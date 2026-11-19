public enum ToolModule: String, CaseIterable, Identifiable, Sendable {
    case project, fullRefactor, incremental, flutter, pods, swiftClasses, methods, injection, steganography, models, recovery
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .project: "项目概览"
        case .fullRefactor: "全量 AI 重构"
        case .incremental: "Git 增量重构"
        case .flutter: "Flutter 重构"
        case .pods: "Pod 重命名"
        case .swiftClasses: "Swift 类重命名"
        case .methods: "方法名混淆"
        case .injection: "代码注入"
        case .steganography: "数据隐写"
        case .models: "AI 模型"
        case .recovery: "任务与恢复"
        }
    }
    public var symbol: String {
        switch self {
        case .project: "folder"
        case .recovery: "clock.arrow.circlepath"
        case .models: "cpu"
        case .incremental: "arrow.triangle.branch"
        default: "curlybraces"
        }
    }
    public var isImplemented: Bool { self == .project || self == .recovery }
    public var availabilityLabel: String { isImplemented ? "基础能力" : "待实现" }
}
