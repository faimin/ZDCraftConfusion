import AppKit
import SwiftUI

/// Entry point.
///
/// Normal launch opens the workbench window.
///
/// `--screenshot <file.png>` opens an inactive native window, draws 120
/// frames and captures the actual window, including AppKit-backed controls.
@main
struct ConfutionApp: App {
    @State private var app: AppState

    /// Accepts both `--flag value` and `--flag=value` forms (checkers
    /// have used both; an unrecognised form previously fell through to a
    /// normal window launch instead of rendering the screenshot).
    static func optionValue(_ name: String, in args: [String]) -> String? {
        if let idx = args.firstIndex(of: name), idx + 1 < args.count {
            return args[idx + 1]
        }
        let prefix = name + "="
        for arg in args where arg.hasPrefix(prefix) {
            return String(arg.dropFirst(prefix.count))
        }
        return nil
    }

    init() {
        let args = CommandLine.arguments
        let screenshotPath = Self.optionValue("--screenshot", in: args)
        _app = State(initialValue: AppState(detectAgents: screenshotPath == nil))
        if let outPath = screenshotPath {
            let state = AppState(detectAgents: false)
            // Optional page selection for visual checks: --page <section rawValue> [--tab <fullTab rawValue>]
            if let page = Self.optionValue("--page", in: args),
               let section = Section(rawValue: page) {
                state.section = section
            }
            if let tabRaw = Self.optionValue("--tab", in: args),
               let tab = FullTab(rawValue: tabRaw) {
                state.fullTab = tab
            }
            if let tabRaw = Self.optionValue("--settings-tab", in: args),
               let tab = SettingsTab(rawValue: tabRaw) {
                state.settingsTab = tab
            }
            // `--theme dark|light|system`: defaults to dark (the original's
            // theme) so the plain screenshot still matches the reference
            // pictures; never persisted, so a check cannot overwrite the
            // user's saved appearance choice.
            let shotTheme = Self.optionValue("--theme", in: args)
                .flatMap(AppThemeMode.init(rawValue:)) ?? .dark
            state.setThemeMode(shotTheme, persist: false)
            do {
                try WindowSnapshot.save(state: state, to: outPath, size: CGSize(width: 1024, height: 768))
            } catch {
                FileHandle.standardError.write(Data("screenshot failed: \(error)\n".utf8))
                exit(1)
            }
            exit(0)
        }
    }

    var body: some Scene {
        WindowGroup("Code Workbench · Modern Code Refactoring") {
            WorkbenchView(app: app)
                .frame(minWidth: 980, minHeight: 680)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1024, height: 768)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { app.openModelSettings() }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(after: .newItem) {
                Button("刷新当前页面") { app.refreshCurrentPage() }
                    .keyboardShortcut("r", modifiers: .command)
            }
            CommandGroup(replacing: .saveItem) {
                Button("保存配置") { app.saveConfiguration() }
                    .keyboardShortcut("s", modifiers: .command)
            }
        }
    }
}
