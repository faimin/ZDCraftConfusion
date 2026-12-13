import AppKit
import SwiftUI
import Testing
@testable import ConfutionApp

/// Switching editor rows through a real SwiftUI view must preserve routing.
@MainActor
@Test func editingConfigurationKeepsSavedCustomEndpoint() async throws {
    let state = selectionLayoutFixture()
    state.apiConfigs[2].apiURL = "https://fixture.invalid/custom/v1/chat/completions"
    let host = NSHostingView(rootView: ModelSettingsView(app: state))
    host.frame = CGRect(x: 0, y: 0, width: 740, height: 600)
    settleSelectionLayout(host)
    state.selectedConfigID = state.apiConfigs[2].id
    settleSelectionLayout(host)
    #expect(state.apiConfigs[2].apiURL == "https://fixture.invalid/custom/v1/chat/completions")
    #expect(state.activeConfigID == state.apiConfigs[1].id)

    // Optional review artifacts use fixture data only, and live inside app/.
    if let directory = ProcessInfo.processInfo.environment["CONFUTION_LAYOUT_SHOTS"] {
        for width: CGFloat in [288, 732] {
            let pickerHost = NSHostingView(rootView: ExecutionChoiceView(app: state, showsManageButton: true)
                .frame(width: width, height: 220)
                .environment(\.colorScheme, .dark)
                .foregroundStyle(Color.cfText).background(Color.cfBackground))
            pickerHost.frame = CGRect(x: 0, y: 0, width: width, height: 220)
            settleSelectionLayout(pickerHost)
            try saveReviewImage(pickerHost, directory: directory, name: "selection-\(Int(width))")
        }
        for (name, id) in [("api-cloud-edit", state.apiConfigs[0].id), ("api-local-edit", state.apiConfigs[1].id)] {
            state.selectedConfigID = id
            let host = NSHostingView(rootView: SettingsPageView(app: state)
                .environment(\.colorScheme, .dark)
                .foregroundStyle(Color.cfText).background(Color.cfBackground))
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 780, height: 900),
                styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            host.frame = CGRect(x: 0, y: 0, width: 780, height: 900)
            settleSelectionLayout(host)
            try saveReviewImage(host, directory: directory, name: name)
            window.close()
        }
        state.settingsTab = .general
        try await renderAgentSettingsArtifacts(state: state, directory: directory)
    }
}

@MainActor private func renderAgentSettingsArtifacts(state: AppState, directory: String) async throws {
    let content = SettingsPageView(app: state).frame(width: 760, height: 620)
        .environment(\.colorScheme, .dark).foregroundStyle(Color.cfText).background(Color.cfBackground)
    let host = NSHostingView(rootView: content)
    host.sizingOptions = []
    host.frame = CGRect(x: 0, y: 0, width: 760, height: 620)
    settleSelectionLayout(host)
    try saveReviewImage(host, directory: directory, name: "agent-permission-settings")

    state.permissionRequests = [AgentPermissionRequest(id: UUID(), sessionID: nil,
        title: "执行工具 · Feature.swift", detail: "Codex（ACP） · Feature.swift\n类型：execute\n命令：swift build\n本次请求只用于检查审批窗口布局。")]
    try await renderReviewArtifact(AgentPermissionReview(app: state).background(Color.cfPanel),
        size: NSSize(width: 608, height: 440),
        to: URL(fileURLWithPath: directory).appendingPathComponent("agent-permission-review.png"))
}

@MainActor
private func selectionLayoutFixture() -> AppState {
    let state = AppState(detectAgents: false)
    let local = APIConfig(name: "本机 Codex", provider: "本机智能体", agentName: "Codex")
    state.apiConfigs = [APIConfig(name: "OpenAI 兼容（待配置）", provider: "OpenAI 兼容"), local,
                        APIConfig(name: "云端备用模型配置（长名称布局检查）", provider: "OpenAI", apiKey: "fixture", model: "fixture-model-with-long-name")]
    state.agents = [DetectedAgent(name: "Codex", cliPath: "/fixture/codex", adapterPath: nil, acpArguments: [], execKind: "codex"),
                    DetectedAgent(name: "Claude Code", cliPath: "/fixture/claude", adapterPath: nil, acpArguments: [], execKind: "claude")]
    state.selectedConfigID = local.id
    state.activeConfigID = local.id
    state.section = .settings
    return state
}

@MainActor
private func settleSelectionLayout(_ host: NSView) {
    host.appearance = NSAppearance(named: .darkAqua)
    for _ in 0..<8 {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }
}

@MainActor
private func saveReviewImage(_ host: NSView, directory: String, name: String) throws {
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    let png = try #require(bitmap.representation(using: .png, properties: [:]))
    let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try png.write(to: url)
}
