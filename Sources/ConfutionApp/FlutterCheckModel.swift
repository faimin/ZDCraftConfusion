import Foundation
import Observation
import ConfutionCore

/// Native entry for the Core one-shot Flutter execution gate. Runs explicitly selected
/// `flutter analyze/test --no-pub` against a private copy of the reviewed original sources.
/// No candidate overlay, dependency acquisition or descendant ownership is provided here.
@MainActor @Observable
final class FlutterCheckModel {
    var executablePath = "" { didSet { if oldValue != executablePath { reset() } } }
    var runsAnalyze = true { didSet { if oldValue != runsAnalyze { reset() } } }
    var runsTest = false { didSet { if oldValue != runsTest { reset() } } }
    private(set) var consent: FlutterExecutionConsent?
    private(set) var result: FlutterProjectValidationResult?
    private(set) var busy = false
    var status = "选择本机 Flutter 可执行文件和检查项；审阅前不会执行任何命令。"
    private var gate: FlutterExecutionConsentGate?
    private var revision = UUID()

    func reset() {
        revision = UUID()
        if let gate, let id = consent?.id { Task { await gate.discard(id: id) } }
        consent = nil
        result = nil
        busy = false
        status = "配置已更改；需重新审阅后才会执行。"
    }

    func prepare(_ project: FlutterProject) async {
        guard !busy else { return }
        let path = executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard path.hasPrefix("/"), !path.contains("\0") else {
            status = "请填写 Flutter 可执行文件的绝对路径；不会搜索 PATH 或下载 SDK。"; return
        }
        var checks: Set<FlutterProjectCheck> = []
        if runsAnalyze { checks.insert(.analyze) }
        if runsTest { checks.insert(.test) }
        guard !checks.isEmpty else { status = "请至少选择 analyze 或 test。"; return }
        let request = UUID()
        revision = request
        let gate = FlutterExecutionConsentGate(executable: URL(fileURLWithPath: path))
        self.gate = gate
        consent = nil
        result = nil
        busy = true
        defer { if revision == request { busy = false } }
        let access = project.snapshot.root.startAccessingSecurityScopedResource()
        defer { if access { project.snapshot.root.stopAccessingSecurityScopedResource() } }
        do {
            let value = try await gate.prepare(project, checks: checks)
            guard revision == request, !Task.isCancelled else { await gate.discard(id: value.id); return }
            consent = value
            status = "请审阅执行范围与风险后确认；尚未运行命令。"
        } catch {
            if revision == request { status = "无法准备检查：可执行文件不可用、pubspec 已变化或源码超出限制；未执行命令。" }
        }
    }

    func confirm(_ approval: FlutterExecutionConsent, acknowledgesRisk: Bool) async {
        guard !busy, consent?.id == approval.id, let gate else { return }
        // Checked before the gate: the Core confirmation consumes the approval either way.
        guard acknowledgesRisk else { status = "请先确认受信任执行风险；未执行命令。"; return }
        let request = revision
        consent = nil
        busy = true
        defer { if revision == request { busy = false } }
        status = "正在私有副本中执行所选检查…"
        let access = approval.root.startAccessingSecurityScopedResource()
        defer { if access { approval.root.stopAccessingSecurityScopedResource() } }
        do {
            let value = try await gate.confirm(id: approval.id, acknowledgesTrustedExecution: true)
            guard revision == request else { return }
            result = value
            status = "analyze：\(Self.label(value.analyze)) · test：\(Self.label(value.test))。仅针对审阅时的原始源码私有副本；不代表候选、依赖或构建通过，项目未修改。"
        } catch {
            if revision == request { status = "检查未完成：可执行文件或项目在审阅后发生变化，或执行失败；项目未修改。" }
        }
    }

    static func label(_ status: FlutterProjectCheckStatus) -> String {
        switch status {
        case .passed: "通过"
        case .failed: "失败"
        case .unavailable: "不可用"
        case .timedOut: "超时"
        case .notRequested: "未请求"
        }
    }
}
