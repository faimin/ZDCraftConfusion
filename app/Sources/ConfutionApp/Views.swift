import AppKit
import SwiftUI

// Workbench palette. Dark values are sampled from the reference screenshots
// (the original's default theme); light values mirror the same blue-grey
// hues so every panel keeps the same hierarchy in亮色模式. The original
// also ships a light theme module (ui.themes.light_theme); its exact
// colours were not decoded — the light palette here is estimated.
extension Color {
    private static func dyn(light: (r: CGFloat, g: CGFloat, b: CGFloat),
                            dark: (r: CGFloat, g: CGFloat, b: CGFloat)) -> Color {
        Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
            let p = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: p.r, green: p.g, blue: p.b, alpha: 1)
        }))
    }

    static let cfBackground = dyn(light: (0.957, 0.961, 0.969), dark: (13/255, 17/255, 23/255))
    static let cfPanel = dyn(light: (1.000, 1.000, 1.000), dark: (22/255, 27/255, 34/255))
    static let cfPanelBorder = dyn(light: (0.847, 0.867, 0.902), dark: (48/255, 54/255, 61/255))
    static let cfField = dyn(light: (0.937, 0.949, 0.965), dark: (22/255, 27/255, 34/255))
    static let cfRow = dyn(light: (0.945, 0.953, 0.969), dark: (22/255, 27/255, 34/255))
    static let cfAccent = dyn(light: (31/255, 111/255, 235/255), dark: (31/255, 111/255, 235/255))
    static let cfText = dyn(light: (0.086, 0.106, 0.141), dark: (0.910, 0.914, 0.937))         // #161B24 / #E8E9EF
    static let cfSecondary = dyn(light: (0.365, 0.408, 0.471), dark: (0.604, 0.647, 0.710))    // #5D6878 / #9AA5B5
    static let cfGreen = dyn(light: (0.118, 0.557, 0.243), dark: (0.184, 0.659, 0.310))
    static let cfRed = dyn(light: (0.855, 0.188, 0.145), dark: (0.941, 0.267, 0.220))
    static let cfGoldBorder = dyn(light: (0.780, 0.663, 0.380), dark: (0.420, 0.353, 0.204))
    static let cfTab = dyn(light: (0.890, 0.906, 0.933), dark: (0.137, 0.153, 0.184))          // #E3E7EE / #232933
    static let cfSidebar = dyn(light: (0.914, 0.929, 0.949), dark: (13/255, 17/255, 23/255))
    static let cfChrome = dyn(light: (0.906, 0.922, 0.941), dark: (13/255, 17/255, 23/255))
    static let cfTextBox = dyn(light: (0.933, 0.945, 0.961), dark: (0.078, 0.098, 0.129))      // #EEF1F5 / #141A21
    static let cfSelectedTab = dyn(light: (1.000, 1.000, 1.000), dark: (0.106, 0.129, 0.176))  // #FFFFFF / #1B212E
    static let cfPlaceholder = dyn(light: (0.545, 0.584, 0.647), dark: (0.420, 0.450, 0.520))
    static let cfHeader = dyn(light: (0.137, 0.169, 0.220), dark: (0.000, 0.000, 0.000))       // #232B38 / #000000
    static let cfWarningBg = dyn(light: (1.000, 0.953, 0.851), dark: (0.160, 0.130, 0.080))
}

// Set when rendering the off-screen screenshot: AppKit-backed controls
// (text fields, checkboxes, scroll views) render incorrectly through
// ImageRenderer, so those components draw static placeholders instead.
struct ScreenshotModeKey: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    var cfScreenshotMode: Bool {
        get { self[ScreenshotModeKey.self] }
        set { self[ScreenshotModeKey.self] = newValue }
    }
}

// MARK: - Shared components

struct BlueButton: View {
    let title: String
    var width: CGFloat? = nil
    var height: CGFloat = 28
    var disabled: Bool = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(width: width, height: height)
        }
        .buttonStyle(.plain)
        .background(disabled ? Color.gray.opacity(0.5) : Color.cfAccent)
        .cornerRadius(6)
        .disabled(disabled)
    }
}

struct GreenButton: View {
    let title: String
    var disabled: Bool = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white)
                .padding(.horizontal, 14).frame(height: 28)
        }
        .buttonStyle(.plain)
        .background(disabled ? Color.gray.opacity(0.5) : Color.cfGreen)
        .cornerRadius(6)
        .disabled(disabled)
    }
}

struct RedButton: View {
    let title: String
    var disabled: Bool = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white)
                .padding(.horizontal, 14).frame(height: 28)
        }
        .buttonStyle(.plain)
        .background(disabled ? Color.gray.opacity(0.5) : Color.cfRed)
        .cornerRadius(6)
        .disabled(disabled)
    }
}


struct CfCheckbox: View {
    @Binding var isOn: Bool
    var body: some View {
        Button { isOn.toggle() } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 3)
                    .fill(isOn ? Color.cfAccent : Color.clear)
                    .frame(width: 15, height: 15)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(isOn ? Color.cfAccent : Color.cfSecondary, lineWidth: 1.2))
                if isOn {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

struct DarkField: View {
    @Binding var text: String
    var placeholder: String = ""
    var secure: Bool = false
    var width: CGFloat? = nil
    @Environment(\.cfScreenshotMode) private var screenshotMode
    var body: some View {
        Group {
            if screenshotMode {
                Text(text.isEmpty ? placeholder : (secure ? "••••••••••••" : text))
                    .foregroundStyle(text.isEmpty ? Color.cfPlaceholder : Color.cfText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(1)
            } else if secure {
                SecureField(placeholder, text: $text)
            } else {
                TextField(placeholder, text: $text)
            }
        }
        .textFieldStyle(.plain)
        .font(.system(size: 12.5))
        .foregroundStyle(Color.cfText)
        .padding(.horizontal, 8)
        .frame(minWidth: 0, maxWidth: width == nil ? .infinity : nil)
        .frame(width: width, height: 28)
        .background(Color.cfField)
        .cornerRadius(6)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.cfPanelBorder, lineWidth: 1))
    }
}

struct Panel<Content: View>: View {
    var title: String? = nil
    var goldBorder: Bool = false
    var background: Color = .cfPanel
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.cfText)
            }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background)
        .cornerRadius(8)
        .overlay(RoundedRectangle(cornerRadius: 8)
            .stroke(goldBorder ? Color.cfGoldBorder : Color.cfPanelBorder, lineWidth: 1))
    }
}

/// Keeps related controls together, moving actions to a second row when the
/// available pane is too narrow. Labels retain their readable, natural width.
struct ResponsiveToolbar<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                leading.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 12)
                trailing.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 8) {
                leading
                trailing.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MiniStepper: View {
    @Binding var value: Int
    var range: ClosedRange<Int> = 0...9999
    @Environment(\.cfScreenshotMode) private var screenshotMode
    var body: some View {
        if screenshotMode {
            HStack(spacing: 0) {
                Text("\(value)").font(.system(size: 12.5)).foregroundStyle(Color.cfText)
                    .frame(width: 46, height: 28).background(Color.cfField)
                VStack(spacing: 1) {
                    stepIcon(symbol: "chevron.up")
                    stepIcon(symbol: "chevron.down")
                }
            }
            .cornerRadius(5)
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.cfPanelBorder, lineWidth: 1))
            .clipped()
        } else {
            stepperBody
        }
    }
    private func stepIcon(symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 7, weight: .bold)).foregroundStyle(.white)
            .frame(width: 18, height: 13).background(Color.cfAccent)
    }
    private var stepperBody: some View {
        HStack(spacing: 0) {
            TextField("", value: $value, format: .number)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.cfText)
                .multilineTextAlignment(.center)
                .frame(width: 46, height: 28)
                .background(Color.cfField)
            VStack(spacing: 1) {
                stepButton(symbol: "chevron.up") { value = min(range.upperBound, value + 1) }
                stepButton(symbol: "chevron.down") { value = max(range.lowerBound, value - 1) }
            }
        }
        .cornerRadius(5)
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.cfPanelBorder, lineWidth: 1))
        .clipped()
    }
    private func stepButton(symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 7, weight: .bold)).foregroundStyle(.white)
                .frame(width: 18, height: 13).background(Color.cfAccent)
        }
        .buttonStyle(.plain)
    }
}

struct ScrollTextBox: View {
    let text: String
    var minHeight: CGFloat = 90
    var placeholder: String? = nil
    @Environment(\.cfScreenshotMode) private var screenshotMode
    var body: some View {
        Group {
            if screenshotMode {
                Text(text.isEmpty ? (placeholder ?? "") : text)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(text.isEmpty ? Color.cfSecondary : Color.cfText)
                    .padding(8)
                    .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
                    .lineLimit(14)
            } else {
                ScrollView {
                    Text(text.isEmpty ? (placeholder ?? "") : text)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(text.isEmpty ? Color.cfSecondary : Color.cfText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .textSelection(.enabled)
                }
                .frame(minHeight: minHeight)
            }
        }
        .background(Color.cfTextBox)
        .cornerRadius(6)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.cfPanelBorder, lineWidth: 1))
    }
}

/// ScrollView in normal windows; plain (clipped) stack for off-screen screenshots,
/// where NSScrollView-backed content does not draw through ImageRenderer.
struct ScrollOrStack<Content: View>: View {
    @Environment(\.cfScreenshotMode) private var screenshotMode
    @ViewBuilder var content: Content
    var body: some View {
        if screenshotMode {
            // Anchor to the top so a page taller than the shot frame
            // crops at the bottom instead of losing its first panels.
            content.frame(maxHeight: .infinity, alignment: .topLeading).clipped()
        } else {
            ScrollView { content }
        }
    }
}

/// Menu-style picker that also draws correctly in screenshot mode.
struct MenuPicker<T: Hashable>: View {
    let options: [T]
    @Binding var selection: T
    var width: CGFloat? = nil
    let label: (T) -> String
    @Environment(\.cfScreenshotMode) private var screenshotMode
    var body: some View {
        if screenshotMode {
            HStack(spacing: 6) {
                Text(label(selection)).font(.system(size: 12.5)).foregroundStyle(Color.cfText)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(Color.cfSecondary)
            }
            .padding(.horizontal, 8)
            .frame(width: width, height: 28)
            .background(Color.cfField)
            .cornerRadius(6)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.cfPanelBorder, lineWidth: 1))
        } else {
            Picker("", selection: $selection) {
                ForEach(options, id: \.self) { option in
                    Text(label(option)).tag(option)
                }
            }
            .pickerStyle(.menu)
            .frame(width: width)
        }
    }
}

struct DarkTextEditor: View {
    @Binding var text: String
    var height: CGFloat = 70
    @Environment(\.cfScreenshotMode) private var screenshotMode
    var body: some View {
        if screenshotMode {
            Text(text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Color.cfText)
                .lineLimit(6)
                .padding(8)
                .frame(maxWidth: .infinity).frame(height: height, alignment: .topLeading)
                .background(Color.cfField)
                .cornerRadius(6)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.cfPanelBorder, lineWidth: 1))
        } else {
            TextEditor(text: $text)
                .font(.system(size: 11, design: .monospaced))
                .scrollContentBackground(.hidden)
                .foregroundStyle(Color.cfText)
                .frame(height: height)
                .background(Color.cfField).cornerRadius(6)
        }
    }
}


struct SegmentedTabs<T: Hashable>: View {
    let tabs: [T]
    @Binding var selection: T
    var labels: [T: String]

    private func tabLabel(for tab: T) -> Text {
        let isSelected = selection == tab
        return Text(labels[tab] ?? "\(tab)")
            .font(.system(size: 12.5))
            .foregroundStyle(isSelected ? Color.cfText : Color.cfSecondary)
    }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(tabs, id: \.self) { tab in
                Button { selection = tab } label: {
                    tabLabel(for: tab)
                        .frame(minWidth: 96, maxWidth: .infinity, maxHeight: 29)
                        .background(selection == tab ? Color.cfSelectedTab : Color.cfTab)
                        .cornerRadius(6)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(selection == tab ? Color.cfAccent : Color.clear, lineWidth: 1.2)
                        )
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }
}

// MARK: - Root workbench

struct WorkbenchView: View {
    @Bindable var app: AppState

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                SidebarView(app: app)
                VStack(spacing: 0) {
                    if app.isCheckingCompilationRecovery || !app.compilationRecoveryIssues.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(app.isCheckingCompilationRecovery ? "正在检查中断编译的原文恢复…" : "编译恢复需要处理，文件修改暂不可用",
                                  systemImage: "exclamationmark.triangle")
                            ForEach(app.compilationRecoveryIssues, id: \.self) { issue in
                                Text(issue).font(.caption).textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if !app.isCheckingCompilationRecovery {
                                Button("重新检查并恢复") { Task { await app.recoverInterruptedCompilation() } }
                                    .disabled(app.isRunning)
                            }
                        }
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.cfWarningBg)
                    }
                    pageContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.top, 8)
                        .padding(.bottom, 10)
                    if let title = app.pendingPermissionTitle {
                        permissionBanner(title: title)
                    }
                    LogPanelView(app: app)
                }
                .frame(minWidth: 0, maxWidth: .infinity)
            }
            statusBar
        }
        .background(Color.cfBackground)
        .foregroundStyle(Color.cfText)
        .preferredColorScheme(app.themeMode.colorScheme)
        .sheet(isPresented: Binding(get: { !app.permissionRequests.isEmpty }, set: { _ in })) {
            AgentPermissionReview(app: app)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("刷新", systemImage: "arrow.clockwise") {
                    app.refreshCurrentPage()
                }
                .help("刷新当前页面（⌘R）")
                Button("保存配置", systemImage: "square.and.arrow.down") {
                    app.saveConfiguration()
                }
                .help("保存配置（⌘S）")
            }
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        switch app.section {
        case .full: FullPageView(app: app)
        case .incremental: IncrementalPageView(app: app)
        case .flutter: FlutterPageView(app: app)
        case .pod: PodPageView(app: app)
        case .swiftRename: SwiftRenamePageView(app: app)
        case .oc: OCPageView(app: app)
        case .injection: InjectionPageView(app: app)
        case .stego: StegoPageView(app: app)
        case .settings: SettingsPageView(app: app)
        case .help: HelpPageView(app: app)
        }
    }

    private func permissionBanner(title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("等待审批 \(app.permissionRequests.count) 项：\(title)").font(.system(size: 12.5, weight: .semibold))
                if let detail = app.pendingPermissionDetail, !detail.isEmpty {
                    Text(detail).font(.system(size: 11)).foregroundStyle(Color.cfSecondary).lineLimit(2)
                }
            }
            Spacer()
            Text("请在审批窗口中处理").font(.caption).foregroundStyle(Color.cfSecondary)
        }
        .padding(10)
        .background(Color.cfWarningBg)
        .overlay(Rectangle().stroke(Color.orange.opacity(0.6), lineWidth: 1))
    }

    private var statusBar: some View {
        HStack(spacing: 16) {
            Text(app.statusText).font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
            Spacer()
            HStack(spacing: 4) {
                Image(systemName: "folder").font(.system(size: 11))
                Text(app.projectPath.isEmpty ? "选择项目" : (app.projectPath as NSString).lastPathComponent)
            }
            Text("\(app.scannedFiles.count) files")
            Text("UTF-8")
            HStack(spacing: 4) {
                Image(systemName: "doc").font(.system(size: 11))
                Text("Unknown")
            }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(Color.cfSecondary)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(Color.cfChrome)
        .overlay(Rectangle().stroke(Color.cfPanelBorder, lineWidth: 0.5))
    }
}

struct SidebarView: View {
    @Bindable var app: AppState
    @Environment(\.colorScheme) private var colorScheme

    private let icons: [Section: String] = [
        .full: "shippingbox.fill",
        .incremental: "arrow.triangle.2.circlepath",
        .flutter: "hammer.fill",
        .pod: "doc.text.fill",
        .swiftRename: "curlybraces.square.fill",
        .oc: "wrench.and.screwdriver.fill",
        .injection: "syringe.fill",
        .stego: "eye.slash.fill",
        .settings: "gearshape.fill",
        .help: "questionmark.circle.fill",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("导航").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.cfSecondary).padding(.top, 8)
            Rectangle().fill(Color.cfPanelBorder).frame(height: 1).padding(.vertical, 6)

            ForEach([Section.full, .incremental, .flutter, .pod, .swiftRename, .oc, .injection, .stego], id: \.self) { item in
                navRow(item)
            }
            Rectangle().fill(Color.cfPanelBorder).frame(height: 1).padding(.vertical, 3)
            navRow(.settings)
            navRow(.help)
            Spacer()
            // Quick dark/light flip (the full choice incl. 跟随系统 lives
            // on the Settings page). Toggles to the explicit opposite of
            // what is on screen, so it also exits 跟随系统 cleanly.
            Button { app.toggleThemeQuick(currentIsLight: colorScheme == .light) } label: {
                HStack(spacing: 9) {
                    Image(systemName: app.themeMode.symbol)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.cfSecondary)
                        .frame(width: 18)
                    Text(app.themeMode.label).font(.system(size: 13))
                    Spacer()
                    Text(app.themeMode == .dark ? "亮色" : (app.themeMode == .light ? "深色" : ""))
                        .font(.system(size: 11)).foregroundStyle(Color.cfSecondary)
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Color.cfRow)
                .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help("切换深色 / 亮色模式（选择会保存在本机）")
        }
        .padding(12)
        .frame(width: 248)
        .background(Color.cfSidebar)
        .overlay(Rectangle().stroke(Color.cfPanelBorder, lineWidth: 0.5))
    }

    private func navRow(_ item: Section) -> some View {
        let selected = app.section == item
        return Button { app.section = item } label: {
            HStack(spacing: 9) {
                Image(systemName: icons[item] ?? "circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(selected ? .white : Color.cfSecondary)
                    .frame(width: 18)
                Text(item.rawValue)
                    .font(.system(size: 13))
                    .foregroundStyle(selected ? .white : Color.cfText)
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(selected ? Color.cfAccent : Color.cfRow)
            .cornerRadius(6)
        }
        .buttonStyle(.plain)
    }
}

struct LogPanelView: View {
    @Bindable var app: AppState
    @Environment(\.cfScreenshotMode) private var screenshotMode
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                BlueButton(title: "清空日志", width: 82) { app.clearLogs() }
                if app.discardedLogEntries > 0 {
                    Text("仅显示最近 \(RecentLogText.maximumEntries) 条日志")
                        .font(.system(size: 11)).foregroundStyle(Color.cfSecondary)
                }
            }
            if screenshotMode {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(app.logs.suffix(5)) { entry in
                        Text("[\(entry.time)] [未命名标签页] \(entry.text)")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(Color.cfText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(8)
                .frame(height: 96, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.cfPanel)
                .cornerRadius(8)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.cfPanelBorder, lineWidth: 1))
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(app.logs) { entry in
                                Text("[\(entry.time)] [未命名标签页] \(entry.text)")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(Color.cfText)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onChange(of: app.logs.last?.id) { _, _ in
                        if let last = app.logs.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .frame(height: 96)
                .background(Color.cfBackground)
                .cornerRadius(8)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.cfPanelBorder, lineWidth: 1))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .frame(height: 150)
        .background(Color.cfSidebar)
        .overlay(Rectangle().stroke(Color.cfPanelBorder, lineWidth: 0.5))
    }
}

// MARK: - 全量混淆

struct FullPageView: View {
    @Bindable var app: AppState
    var body: some View {
        VStack(spacing: 10) {
            SegmentedTabs(tabs: FullTab.allCases, selection: $app.fullTab,
                          labels: Dictionary(uniqueKeysWithValues: FullTab.allCases.map { ($0, $0.rawValue) }))
            Group {
                switch app.fullTab {
                case .basic: FullBasicView(app: app)
                case .advanced: FullAdvancedView(app: app)
                case .execution: FullExecutionView(app: app)
                case .codeSwitch: FullCodeSwitchView(app: app)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(12)
            .background(Color.cfBackground)
            .cornerRadius(8)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.cfPanelBorder, lineWidth: 1))
        }
        .padding(12)
    }
}

struct FullBasicView: View {
    @Bindable var app: AppState
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Panel(title: "源码目录配置", background: .cfBackground) {
                HStack(spacing: 10) {
                    Text("源码目录").font(.system(size: 12.5)).frame(width: 64, alignment: .leading)
                    DarkField(text: $app.projectPath, placeholder: "选择要重构的iOS/macOS项目目录")
                    BlueButton(title: "浏览", width: 76) { app.browseAndScanProject() }
                }
            }
            Panel(title: "混淆进度管理", background: .cfBackground) {
                HStack(spacing: 12) {
                    CfCheckbox(isOn: $app.resumeProgress)
                    Text("从上次进度继续").font(.system(size: 12.5))
                    BlueButton(title: "清除进度") { app.clearProgress() }
                }
                HStack(spacing: 10) {
                    Text("跳过前").font(.system(size: 12.5))
                    MiniStepper(value: $app.skipFiles, range: 0...99999)
                    Text("个文件开始处理").font(.system(size: 12.5))
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4).fill(Color.cfField)
                        RoundedRectangle(cornerRadius: 4).fill(Color.cfAccent)
                            .frame(width: max(0, min(1, app.progress)) * geo.size.width)
                        Text("\(Int(app.progress * 100))%")
                            .font(.system(size: 11))
                            .frame(width: geo.size.width, alignment: .center)
                    }
                }
                .frame(height: 16)
                if !app.scannedFiles.isEmpty {
                    Text(app.lastScanText).font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                }
            }
            Spacer()
        }
    }
}

struct FullAdvancedView: View {
    @Bindable var app: AppState
    var body: some View {
        ScrollOrStack {
            VStack(alignment: .leading, spacing: 12) {
                Panel(title: "黑名单管理") {
                    HStack(spacing: 10) {
                        Text("规则:").font(.system(size: 12.5))
                        DarkField(text: $app.blacklistInput, placeholder: "正则表达式，如：.*\\.test\\.(m|h|swift|mm)$")
                        BlueButton(title: "添加", width: 76) { app.addBlacklistRule(app.blacklistInput) }
                    }
                    HStack(spacing: 8) {
                        Text("快速添加:").font(.system(size: 12.5))
                        BlueButton(title: "测试文件") { app.addBlacklistRule(".*\\.test\\.(m|h|swift|mm)$") }
                        BlueButton(title: "Pods目录") { app.addBlacklistRule(".*/Pods/.*") }
                        BlueButton(title: "构建目录") { app.addBlacklistRule(".*/build/.*") }
                        BlueButton(title: "DerivedData") { app.addBlacklistRule(".*/DerivedData/.*") }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(app.blacklistRules.enumerated()), id: \.offset) { idx, rule in
                            Text(rule)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(Color.cfText)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .background(app.blacklistSelectedIndex == idx ? Color.cfAccent.opacity(0.35) : Color.clear)
                                .cornerRadius(4)
                                .onTapGesture { app.blacklistSelectedIndex = idx }
                        }
                        if app.blacklistRules.isEmpty {
                            Text("（暂无规则）").font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
                        }
                    }
                    .padding(6)
                    .frame(minHeight: 64)
                    .background(Color.cfTextBox)
                    .cornerRadius(6)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.cfPanelBorder, lineWidth: 1))
                    HStack(spacing: 8) {
                        BlueButton(title: "删除选中") { app.deleteSelectedBlacklist() }
                        BlueButton(title: "清空全部") { app.clearBlacklist() }
                        BlueButton(title: "验证规则") { app.validateBlacklist() }
                    }
                }
                Panel(title: "不保护符号目录") {
                    Text("以下目录中的方法/属性名不会被添加到保护列表，可用于排除垃圾代码或不敏感的代码目录。")
                        .font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
                    HStack(spacing: 8) {
                        DarkField(text: $app.unprotectedInput, placeholder: "输入目录路径或点击浏览按钮选择...")
                        BlueButton(title: "浏览", width: 70) {
                            if let p = app.pickDirectory(current: app.unprotectedInput) { app.unprotectedInput = p }
                        }
                        BlueButton(title: "添加", width: 70) {
                            let v = app.unprotectedInput.trimmingCharacters(in: .whitespaces)
                            if !v.isEmpty && !app.unprotectedDirs.contains(v) {
                                app.unprotectedDirs.append(v); app.unprotectedInput = ""
                                app.log("已添加不保护符号目录: \(v)")
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(app.unprotectedDirs, id: \.self) { dir in
                            Button { app.unprotectedSelectedDirectory = dir } label: {
                                HStack {
                                    Image(systemName: app.unprotectedSelectedDirectory == dir ? "checkmark.circle.fill" : "circle")
                                    Text(dir).font(.system(size: 12, design: .monospaced)).lineLimit(2)
                                    Spacer(minLength: 0)
                                }
                                .padding(5).contentShape(Rectangle())
                                .background(app.unprotectedSelectedDirectory == dir ? Color.cfSelectedTab : .clear, in: RoundedRectangle(cornerRadius: 4))
                            }
                            .buttonStyle(.plain).accessibilityLabel("选择目录：" + dir)
                        }
                        if app.unprotectedDirs.isEmpty {
                            Text("（暂无）").font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
                        }
                    }
                    .frame(minHeight: 44)
                    HStack(spacing: 8) {
                        BlueButton(title: "删除选中") {
                            app.removeSelectedUnprotectedDirectory()
                        }
                        .disabled(app.unprotectedSelectedDirectory == nil || app.isRunning)
                        BlueButton(title: "清空全部") { app.unprotectedDirs.removeAll(); app.unprotectedSelectedDirectory = nil }
                            .disabled(app.isRunning)
                        Spacer()
                        Text("💡 修改后需要重新开始AI重构才能生效")
                            .font(.system(size: 11.5)).foregroundStyle(.orange)
                    }
                }
            }
        }
    }
}

struct FullExecutionView: View {
    @Bindable var app: AppState
    var body: some View {
        ScrollOrStack {
            VStack(alignment: .leading, spacing: 12) {
                ExecutionChoiceView(app: app, showsManageButton: true)
                Panel(title: "操作控制") {
                    HStack(spacing: 10) {
                        GreenButton(title: "开始AI重构", disabled: app.isRunning || (try? app.executionTarget()) == nil) { app.startRefactor(source: "full") }
                        RedButton(title: "停止处理", disabled: !app.isRunning) { app.stopRun() }
                        Text("候选 \(app.candidates.count) 个 · 失败 \(app.failedFiles.count) 个")
                            .font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
                    }
                }
                Panel(title: "实时状态") {
                    Text(app.apiStatsText).font(.system(size: 12.5))
                    HStack(spacing: 8) {
                        if app.isRunning { ProgressView().controlSize(.small) }
                        Text(app.currentStatusText).font(.system(size: 12.5))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                CandidateResultsPanel(app: app)
                FailedFilesPanel(app: app)
                ExecutionLogPanel(app: app)
            }
        }
    }
}

struct FullCodeSwitchView: View {
    @Bindable var app: AppState
    var body: some View {
        ScrollOrStack {
        VStack(alignment: .leading, spacing: 14) {
            Panel(title: "代码切换设置") {
                HStack(spacing: 10) {
                    CfCheckbox(isOn: $app.codeSwitchUseMainDir)
                    Text("使用主目录（与基础配置相同的源码目录）").font(.system(size: 12.5))
                }
                HStack(spacing: 10) {
                    Text("自定义目录").font(.system(size: 12.5)).frame(width: 84, alignment: .leading)
                    DarkField(text: $app.codeSwitchCustomDirectory, placeholder: "选择包含源码和备份版本的目录")
                    BlueButton(title: "浏览", width: 76) {
                        if let p = app.pickDirectory(current: app.codeSwitchCustomDirectory) {
                            app.codeSwitchCustomDirectory = p
                            app.codeSwitchUseMainDir = false
                        }
                    }
                }
                Text("当前生效目录：\(app.codeSwitchUseMainDir ? (app.projectPath.isEmpty ? "未选择（先在基础配置选择源码目录）" : app.projectPath) : (app.codeSwitchCustomDirectory.isEmpty ? "未选择自定义目录" : app.codeSwitchCustomDirectory))")
                    .font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
            }.disabled(app.isRunning)
            CodeSwitchPanel(root: app.codeSwitchUseMainDir ? app.projectPath : app.codeSwitchCustomDirectory,
                isRunning: app.isRunning, onLog: { app.executionLog($0) }) { root, entries, paths, direction in
                    app.performCodeSwitch(root: root, entries: entries, paths: paths, direction: direction)
                }
        }
        }
    }
}

// MARK: - 增量混淆

struct IncrementalPageView: View {
    @Bindable var app: AppState
    @State private var selectedTab = "变更文件列表"

    var body: some View {
        ScrollOrStack {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 12) {
                    Panel(title: "Git配置") {
                        Text("基础提交:").font(.system(size: 12.5))
                        DarkField(text: $app.gitBaseCommit, placeholder: "输入基础提交哈希或留空使用HEAD~1")
                        Text("索引范围:").font(.system(size: 12.5))
                        HStack(spacing: 10) {
                            Text("开始:").font(.system(size: 12.5))
                            MiniStepper(value: $app.gitStartIndex)
                        }
                        HStack(spacing: 10) {
                            Text("结束:").font(.system(size: 12.5))
                            MiniStepper(value: $app.gitEndIndex)
                        }
                        HStack(spacing: 8) {
                            CfCheckbox(isOn: $app.gitForceRescan)
                            Text("强制重新扫描").font(.system(size: 12.5))
                        }
                    }
                    Panel(title: "操作控制") {
                        ExecutionChoiceView(app: app, showsManageButton: true)
                        fullWidth("扫描变动") { app.scanGitChanges() }
                        fullWidth("处理变动") {
                            app.processGitChanges()
                        }
                        fullWidth("开始混淆重构") { app.startRefactor(source: "incremental") }
                        fullWidth("重置进度") {
                            app.gitChanged.removeAll(); app.gitSelectedFiles.removeAll()
                            app.gitDiffText = "请选择文件查看diff"; app.log("增量进度已重置")
                        }
                    }
                    Spacer()
                }
                .frame(width: 340)

                VStack(alignment: .leading, spacing: 8) {
                    ResponsiveToolbar {
                        Text("📄 Diff文件预览").font(.system(size: 13, weight: .semibold))
                    } trailing: {
                        HStack(spacing: 8) {
                            BlueButton(title: "✓ 全选") { app.gitSelectedFiles = Set(app.gitChanged) }
                            BlueButton(title: "✕ 取消全选") { app.gitSelectedFiles.removeAll() }
                            BlueButton(title: "重构选中文件") { app.startRefactor(source: "incremental") }
                        }
                    }
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("变更文件列表").font(.system(size: 12.5, weight: .semibold))
                            ScrollOrStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    ForEach(app.gitChanged, id: \.self) { file in
                                        HStack(spacing: 6) {
                                            CfCheckbox(isOn: Binding(get: { app.gitSelectedFiles.contains(file) }, set: { on in if on { app.gitSelectedFiles.insert(file) } else { app.gitSelectedFiles.remove(file) } }))
                                            Text(file).font(.system(size: 11.5, design: .monospaced))
                                                .foregroundStyle(app.gitSelected == file ? Color.cfAccent : Color.cfText)
                                        }
                                        .onTapGesture { Task { await app.selectGitFile(file) } }
                                    }
                                    if app.gitChanged.isEmpty {
                                        Text("尚未扫描（使用全量页的项目目录，点左侧「扫描变动」）")
                                            .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                                    }
                                }
                                .padding(6)
                            }
                            .background(Color.cfTextBox)
                            .cornerRadius(6)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.cfPanelBorder, lineWidth: 1))
                             .frame(maxWidth: .infinity, minHeight: 260, alignment: .topLeading)
                            Text("文件数: \(app.gitChanged.count)")
                                .font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
                        }
                        .frame(minWidth: 140, idealWidth: 180, maxWidth: 210)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(app.gitSelected ?? "请选择文件查看diff")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(Color.cfSecondary)
                                .lineLimit(1).truncationMode(.middle)
                            ScrollTextBox(text: app.gitDiffText, minHeight: 300)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(12)
        }
    }

    private func fullWidth(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12.5)).foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 30)
        }
        .buttonStyle(.plain)
        .background(Color.cfAccent)
        .cornerRadius(6)
    }
}

// MARK: - Flutter 重构

struct FlutterPageView: View {
    @Bindable var app: AppState
    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 12) {
                Panel(title: "项目配置") {
                    Text("项目目录:").font(.system(size: 12.5))
                    HStack(spacing: 8) {
                        DarkField(text: $app.flutterPath, placeholder: "选择 Flutter 项目目录")
                        BlueButton(title: "浏览…", width: 76) { app.browseAndScanFlutter() }
                    }
                    BlueButton(title: "扫描 Dart 文件", width: 150) { app.scanFlutter() }
                    ExecutionChoiceView(app: app, showsManageButton: true)
                    GreenButton(title: "开始Flutter重构", disabled: app.isRunning) { app.startRefactor(source: "flutter") }
                }
                Panel(title: "扫描规则") {
                    Text("跳过目录：\(ConfutionConstants.flutterSkipDirs.sorted().joined(separator: "、"))")
                        .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("不处理 *.g.dart / *.freezed.dart 与以 part of 开头的文件；同样应用黑名单过滤。代码块按类/混入/扩展声明边界切分，缺省上限 \(ConfutionConstants.flutterMaxInputTokensDefault) Token。")
                        .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Text("最大输入 Token").font(.system(size: 12))
                        MiniStepper(value: $app.flutterMaxInputTokens, range: 1000...1000000)
                    }
                }
                Spacer()
            }
            .frame(width: 340)
            Panel(title: "Dart 文件列表（共 \(app.flutterFiles.count) 个，已过滤 \(app.flutterFiltered) 个）") {
                ScrollOrStack {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(app.flutterFiles) { file in
                            HStack {
                                Text(file.relativePath).font(.system(size: 11.5, design: .monospaced))
                                Spacer()
                                Text("\(file.size / 1024) KB").font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                            }
                        }
                        if app.flutterFiles.isEmpty {
                            Text("扫描后在此显示 Dart 文件...")
                                .font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(12)
    }
}

// MARK: - 修改 Pod 名

struct PodPageView: View {
    @Bindable var app: AppState

    private var visibleIndices: [Int] {
        app.pods.indices.filter { idx in
            app.podOnlyLocal ? app.pods[idx].type == "本地" : (app.podShowRemote || app.pods[idx].type == "本地")
        }
    }

    var body: some View {
        ScrollOrStack {
            VStack(spacing: 12) {
                Panel(title: "项目配置") {
                    HStack(spacing: 10) {
                        Text("项目目录:").font(.system(size: 12.5)).fixedSize()
                        DarkField(text: $app.podProjectPath, placeholder: "选择或输入项目根目录路径")
                        Text("浏览...").font(.system(size: 12.5)).foregroundStyle(Color.cfSecondary)
                            .onTapGesture { app.browsePodProject() }
                        BlueButton(title: "扫描项目", width: 88) { app.scanPods() }
                    }
                }
                Panel(title: "扫描信息") {
                    Text(app.podfilePathText).font(.system(size: 12.5))
                        .lineLimit(1).truncationMode(.middle).help(app.podfilePathText)
                    Text(app.podsDirText).font(.system(size: 12.5))
                        .lineLimit(1).truncationMode(.middle).help(app.podsDirText)
                    let local = app.pods.filter { $0.type == "本地" }.count
                    let pending = app.pods.filter { $0.selected && $0.newName != $0.name }.count
                    Text("本地Pod: \(local)  |  远程Pod: \(app.pods.count - local)  |  待重命名: \(pending)")
                        .font(.system(size: 12.5))
                }
                Panel(title: "Pod映射配置") {
                    ResponsiveToolbar {
                        HStack(spacing: 14) {
                            HStack(spacing: 6) {
                                CfCheckbox(isOn: $app.podOnlyLocal)
                                Text("仅显示本地Pod").font(.system(size: 12.5))
                            }
                            HStack(spacing: 6) {
                                CfCheckbox(isOn: $app.podShowRemote)
                                Text("显示远程Pod（只读）").font(.system(size: 12.5))
                            }
                        }
                    } trailing: {
                        HStack(spacing: 12) {
                            Button("全选") { for i in app.pods.indices { app.pods[i].selected = app.pods[i].type == "本地" } }
                                .buttonStyle(.plain).font(.system(size: 12.5))
                            Button("全不选") { for i in app.pods.indices { app.pods[i].selected = false } }
                                .buttonStyle(.plain).font(.system(size: 12.5))
                            BlueButton(title: "智能生成名称") { app.showPodSmartDialog = true }
                        }
                    }
                    mappingTable
                    HStack(spacing: 8) {
                        BlueButton(title: "执行重命名") { app.executePodRename() }
                            .fixedSize(horizontal: true, vertical: false)
                        Text("执行前自动备份，并同步本地源码、Podfile、依赖和工程引用；远程 Pod 只读。")
                            .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
            }
            .padding(12)
        }
        .sheet(isPresented: $app.showPodSmartDialog) {
            VStack(alignment: .leading, spacing: 12) {
                Text("智能生成名称").font(.system(size: 15, weight: .bold))
                Picker("", selection: $app.podSmartStrategy) {
                    Text("添加前缀").tag("添加前缀")
                    Text("添加后缀").tag("添加后缀")
                    Text("替换部分字符").tag("替换部分字符")
                }
                .pickerStyle(.radioGroup)
                Text("参数").font(.system(size: 12.5))
                DarkField(text: $app.podSmartParameter,
                          placeholder: app.podSmartStrategy == "替换部分字符" ? "例如: LM->MC" : (app.podSmartStrategy == "添加后缀" ? "例如: Module" : "例如: MC"))
                HStack {
                    Spacer()
                    BlueButton(title: "取消", width: 80) { app.showPodSmartDialog = false }
                    BlueButton(title: "生成名称", width: 100) {
                        app.applyPodSmartNames()
                        app.showPodSmartDialog = false
                    }
                }
            }
            .padding(18)
            .frame(width: 380)
            .background(Color.cfPanel)
        }
    }

    private var mappingTable: some View {
        GeometryReader { geometry in
            let available = max(0, geometry.size.width - 98)
            let columns: [CGFloat] = [48, 50, available * 0.28, available * 0.32, available * 0.40]
            VStack(spacing: 4) {
                HStack(spacing: 0) {
                    headerCell("重命名", columns[0])
                    headerCell("类型", columns[1])
                    headerCell("原Pod名", columns[2])
                    headerCell("新Pod名", columns[3])
                    headerCell("路径/版本", columns[4])
                }
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(visibleIndices, id: \.self) { idx in
                            HStack(spacing: 0) {
                                CfCheckbox(isOn: Binding(get: { app.pods[idx].selected }, set: { app.pods[idx].selected = $0 }))
                                    .disabled(app.pods[idx].type != "本地")
                                    .frame(width: columns[0], alignment: .leading)
                                Text(app.pods[idx].type).font(.system(size: 12))
                                    .frame(width: columns[1], alignment: .leading)
                                Text(app.pods[idx].name).font(.system(size: 12, design: .monospaced))
                                    .lineLimit(1).truncationMode(.middle).help(app.pods[idx].name)
                                    .padding(.horizontal, 6)
                                    .frame(width: columns[2], alignment: .leading)
                                DarkField(text: Binding(
                                    get: { app.pods[idx].newName },
                                    set: { app.pods[idx].newName = $0 }))
                                    .disabled(app.pods[idx].type != "本地")
                                    .padding(.horizontal, 6)
                                    .frame(width: columns[3])
                                Text(app.pods[idx].pathOrVersion)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(Color.cfSecondary)
                                    .lineLimit(1).truncationMode(.middle).help(app.pods[idx].pathOrVersion)
                                    .padding(.horizontal, 6)
                                    .frame(width: columns[4], alignment: .leading)
                            }
                        }
                        if visibleIndices.isEmpty {
                            Text("扫描项目后在此显示 Pod 列表...")
                                .font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 12)
                        }
                    }
                }
            }
        }
        .frame(height: 180)
    }

    private func headerCell(_ title: String, _ width: CGFloat) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 5)
            .frame(width: width, alignment: .leading)
            .background(Color.cfHeader)
            .cornerRadius(3)
    }
}

// MARK: - Swift 类重命名

struct SwiftRenamePageView: View {
    @Bindable var app: AppState
    @State private var rightTab = "类名列表"
    var body: some View {
        ScrollOrStack {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    BlueButton(title: "🔍 智能扫描") { app.scanSwiftClasses() }
                    BlueButton(title: "✓ 验证") { app.validateSwiftMapping() }
                    Spacer()
                    BlueButton(title: "▶", width: 76) { app.applySwiftRename() }
                    Button("?") { app.section = .help }.buttonStyle(.plain)
                        .foregroundStyle(.red).frame(width: 76, height: 28)
                        .background(Color.cfAccent).cornerRadius(6)
                }
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 12) {
                        Panel(title: "📁 项目配置") {
                            HStack(spacing: 8) {
                                Text("项目目录:").font(.system(size: 12.5)).fixedSize()
                                DarkField(text: $app.swiftPath, placeholder: "选择项目目录")
                            }
                            HStack(spacing: 8) {
                                Spacer(minLength: 0)
                                BlueButton(title: "📁 浏览", width: 76) { app.browseSwiftProject() }
                                BlueButton(title: "🔍 检测", width: 76) { app.scanSwiftClasses() }
                            }
                            Text(app.swiftStatusText).font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                        }
                        Panel(title: "📄 输出配置") {
                            HStack(spacing: 8) {
                                Text("类名文件:").font(.system(size: 12.5)).frame(width: 64, alignment: .leading)
                                DarkField(text: $app.swiftClassFileText, placeholder: "使用智能扫描自动生成...")
                            }
                            HStack(spacing: 8) {
                                Text("映射文件:").font(.system(size: 12.5)).frame(width: 64, alignment: .leading)
                                DarkField(text: $app.swiftMappingFileText, placeholder: "使用智能扫描自动生成...")
                            }
                        }
                        Panel(title: "🎨 混淆配置") {
                            HStack(spacing: 8) {
                                Text("命名策略:").font(.system(size: 12.5))
                                MenuPicker(options: SwiftNamingRules.strategies.map(\.displayName), selection: $app.swiftStrategy, width: 136) { $0 }
                                BlueButton(title: "👁 预览") { app.generateSwiftMapping() }
                            }
                            HStack(spacing: 8) {
                                Text("类名前缀:").font(.system(size: 12.5))
                                DarkField(text: $app.swiftPrefix, width: 80)
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                Text(app.swiftWordListsDirectory.isEmpty ? "命名词库：内置词库" : "命名词库：\(app.swiftWordListsDirectory)")
                                    .font(.system(size: 11)).foregroundStyle(Color.cfSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack(spacing: 8) {
                                    BlueButton(title: "选择词库文件夹") {
                                        if let path = app.pickDirectory(current: app.swiftWordListsDirectory) {
                                            app.swiftWordListsDirectory = path
                                            app.saveConfiguration()
                                        }
                                    }
                                    if !app.swiftWordListsDirectory.isEmpty {
                                        Button("使用内置") {
                                            app.swiftWordListsDirectory = ""
                                            app.saveConfiguration()
                                        }
                                    }
                                }
                                Text("每行一个词；生成时补齐缺失的默认词表，已有文件保留。修改词表后重新生成映射即可生效。")
                                    .font(.system(size: 11)).foregroundStyle(Color.cfSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Text("最小长度 \(ConfutionConstants.swiftMinClassNameLength)，全大写与系统类名会被排除")
                                .font(.system(size: 11)).foregroundStyle(Color.cfSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            BlueButton(title: "生成映射", width: 120) { app.generateSwiftMapping() }
                        }
                        Spacer()
                    }
                    .frame(width: 340)
                    VStack(spacing: 8) {
                        HStack(spacing: 6) {
                            ForEach(["类名列表", "映射预览", "扫描日志"], id: \.self) { tab in
                                Button { rightTab = tab } label: {
                                    Text(tab).font(.system(size: 12))
                                        .foregroundStyle(rightTab == tab ? Color.cfText : Color.cfSecondary)
                                        .padding(.horizontal, 14).frame(height: 28)
                                        .background(rightTab == tab ? Color.cfSelectedTab : Color.cfTab)
                                        .cornerRadius(6)
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                        }
                        Panel(title: nil) {
                            HStack(spacing: 8) {
                                BlueButton(title: "↻ 刷新") { app.scanSwiftClasses() }
                                BlueButton(title: rightTab == "类名列表" ? "⤒ 导出类列表" : "⤒ 导出映射") {
                                    app.chooseSwiftExport(mapping: rightTab != "类名列表")
                                }
                                .disabled(rightTab == "类名列表" ? app.swiftClasses.isEmpty : app.swiftMapping.isEmpty)
                                Spacer()
                                Text("总计: \(app.swiftClasses.count) 个类")
                                    .font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
                            }
                            if rightTab == "类名列表" {
                                ScrollTextBox(
                                    text: app.swiftClasses.map { "\($0.name)  (\($0.file))" }.joined(separator: "\n"),
                                    minHeight: 300, placeholder: "扫描后将在此显示发现的Swift类名...")
                            } else if rightTab == "映射预览" {
                                ScrollTextBox(
                                    text: app.swiftMapping.map { "\($0.oldName) -> \($0.newName)" }.joined(separator: "\n"),
                                    minHeight: 300, placeholder: "生成映射后在此预览（系统类名会被排除）")
                            } else {
                                ScrollTextBox(text: app.swiftLogText, minHeight: 300)
                            }
                        }
                    }
                }
            }
            .padding(12)
        }
    }
}

// MARK: - OC 方法名混淆

struct OCPageView: View {
    @Bindable var app: AppState
    @State private var rightTab = "函数列表"
    var body: some View {
        ScrollOrStack {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    BlueButton(title: "🔍 自动扫描") { app.scanOCMethods() }
                    Spacer()
                    BlueButton(title: "🛡 安全混淆") { app.applyOCMapping(mappings: app.ocMapping) }
                    BlueButton(title: "↩ 回滚") { app.rollbackOC() }
                    BlueButton(title: "▶", width: 76) { app.applyOCMapping(mappings: app.ocMapping) }
                    Button("?") { app.section = .help }.buttonStyle(.plain)
                        .foregroundStyle(.red).frame(width: 76, height: 28)
                        .background(Color.cfAccent).cornerRadius(6)
                }
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 12) {
                        Panel(title: "📁 项目配置") {
                            HStack(spacing: 8) {
                                Text("项目目录:").font(.system(size: 12.5))
                                DarkField(text: $app.ocPath, placeholder: "选择包含OC文件...")
                                BlueButton(title: "📁 浏览", width: 76) { app.browseOCProject() }
                            }
                        }
                        Panel(title: "📋 方法配置") {
                            HStack(spacing: 8) {
                                Text("函数列表:").font(.system(size: 12.5)).frame(width: 64, alignment: .leading)
                                DarkField(text: $app.ocFuncListText, placeholder: "选择或生成函数列表...")
                                BlueButton(title: "📁", width: 52) {
                                    if let p = app.pickFile() { Task { await app.importOCMethods(from: URL(fileURLWithPath: p)) } }
                                }
                            }
                            HStack(spacing: 8) {
                                Text("输出映射:").font(.system(size: 12.5)).frame(width: 64, alignment: .leading)
                                DarkField(text: $app.ocMappingText, placeholder: "输出映射文件...")
                                BlueButton(title: "💾", width: 52) {
                                    if let p = app.pickFile() { app.ocMappingText = p }
                                }
                            }
                            Text("过滤前缀（每行一个，init/set/get/test/_ 默认排除）")
                                .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                            DarkTextEditor(text: $app.ocFilterPrefixesText, height: 64)
                        }
                        Panel(title: "📝 语言选择") {
                            Text("选择要处理的语言类型:").font(.system(size: 12.5))
                            HStack(spacing: 8) {
                                Image(systemName: "circle.fill").font(.system(size: 9)).foregroundStyle(Color.cfAccent)
                                Text("处理 Objective-C 和 Swift").font(.system(size: 12.5))
                            }
                        }
                        Spacer()
                    }
                    .frame(width: 340)
                    VStack(spacing: 8) {
                        HStack(spacing: 6) {
                            ForEach(["函数列表", "映射预览", "工具"], id: \.self) { tab in
                                Button { rightTab = tab } label: {
                                    Text(tab).font(.system(size: 12))
                                        .foregroundStyle(rightTab == tab ? Color.cfText : Color.cfSecondary)
                                        .padding(.horizontal, 14).frame(height: 28)
                                        .background(rightTab == tab ? Color.cfSelectedTab : Color.cfTab)
                                        .cornerRadius(6)
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                        }
                        Panel(title: nil) {
                            if rightTab == "函数列表" {
                                ScrollTextBox(text: app.ocMethods.joined(separator: "\n"), minHeight: 280,
                                              placeholder: "选择函数列表文件后将显示内容预览")
                            } else if rightTab == "映射预览" {
                                ScrollTextBox(text: app.ocMapping.map { "\($0.oldName) -> \($0.newName)" }.joined(separator: "\n"),
                                              minHeight: 280, placeholder: "生成映射后在此预览；回滚使用同一映射反向替换")
                            } else {
                                VStack(alignment: .leading, spacing: 8) {
                                    BlueButton(title: "生成映射") { app.generateOCMapping() }
                                    Text("安全替换会排除属性 getter/setter 配对与常见系统方法名，并做整词边界替换。")
                                        .font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
                                }
                            }
                            HStack(spacing: 8) {
                                BlueButton(title: "↻ 刷新") { app.scanOCMethods() }
                                BlueButton(title: "✎ 编辑") {
                                    if rightTab == "函数列表" {
                                        app.ocFuncListText = app.ocMethods.joined(separator: "\n")
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(12)
        }
    }
}

// MARK: - 代码注入混淆

struct InjectionPageView: View {
    @Bindable var app: AppState
    @Environment(\.cfScreenshotMode) private var screenshotMode
    @State private var rightTab = "处理日志"
    var body: some View {
        ScrollOrStack {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Text("🎯 代码注入混淆").font(.system(size: 16, weight: .bold))
                    Spacer()
                    BlueButton(title: "🚀 开始注入") { app.runInjection() }
                    BlueButton(title: "⏹ 停止") { app.injectStopNote() }
                    Button("?") { app.section = .help }.buttonStyle(.plain)
                        .foregroundStyle(.red).frame(width: 76, height: 28)
                        .background(Color.cfAccent).cornerRadius(6)
                }
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 12) {
                        Panel(title: "📁 项目配置", goldBorder: true) {
                            DarkField(text: $app.injectionPath, placeholder: "选择要处理的项目目录...")
                            HStack(spacing: 8) {
                                Text("处理文件:").font(.system(size: 12.5))
                                CfCheckbox(isOn: $app.injProcessObjC)
                                Text("Objective-C (.m, .mm)").font(.system(size: 12.5))
                                BlueButton(title: "浏览…", width: 70) { app.browseInjectionProject() }
                            }
                        }
                        Panel(title: "⚙ 注入设置", goldBorder: true) {
                            HStack(spacing: 10) {
                                Text("注入比率:").font(.system(size: 12.5))
                                if screenshotMode {
                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            RoundedRectangle(cornerRadius: 2).fill(Color.cfField).frame(height: 4)
                                            RoundedRectangle(cornerRadius: 2).fill(Color.cfAccent)
                                                .frame(width: geo.size.width * CGFloat(app.injRatio) / 100, height: 4)
                                            Circle().fill(Color.cfText)
                                                .frame(width: 13, height: 13)
                                                .offset(x: max(0, geo.size.width * CGFloat(app.injRatio) / 100 - 6))
                                        }
                                    }
                                    .frame(height: 16)
                                } else {
                                    Slider(value: Binding(get: { Double(app.injRatio) }, set: { app.injRatio = Int($0) }), in: 0...100)
                                        .tint(Color.cfAccent)
                                }
                                Text("\(app.injRatio)%").font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
                            }
                            HStack(spacing: 10) {
                                Text("混淆复杂度:").font(.system(size: 12.5))
                                MiniStepper(value: $app.injComplexity, range: ConfutionConstants.injectionComplexityRange)
                                Text("(1=简单, 5=专家级)").font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                            }
                            HStack(spacing: 10) {
                                Text("注入位置:").font(.system(size: 12.5))
                                MenuPicker(options: ConfutionConstants.injectionPositions, selection: $app.injPosition, width: 150) { $0 }
                            }
                            Text("方法过滤正则（每行一条）").font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                            DarkTextEditor(text: $app.injFilterText, height: 72)
                        }
                        Panel(title: "🔧 高级选项", goldBorder: true) {
                            advancedToggle("注入死代码（使用不透明谓词）", $app.injDeadCode)
                            advancedToggle("控制流平坦化（复杂度≥4生效）", $app.injFlatten)
                            advancedToggle("随机化生成（每次结果不同）", $app.injRandomized)
                        }
                        Spacer()
                    }
                    .frame(width: 340)
                    VStack(spacing: 8) {
                        HStack(spacing: 6) {
                            ForEach(["处理日志", "代码预览", "统计信息"], id: \.self) { tab in
                                Button { rightTab = tab } label: {
                                    Text(tab).font(.system(size: 12))
                                        .foregroundStyle(rightTab == tab ? Color.cfText : Color.cfSecondary)
                                        .padding(.horizontal, 14).frame(height: 28)
                                        .background(rightTab == tab ? Color.cfSelectedTab : Color.cfTab)
                                        .cornerRadius(6)
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                        }
                        Panel(title: nil) {
                            if rightTab == "处理日志" {
                                ScrollTextBox(text: app.injectionLogText, minHeight: 300)
                            } else if rightTab == "代码预览" {
                                ScrollTextBox(text: app.injectionPreviewText, minHeight: 300)
                            } else {
                                ScrollTextBox(text: app.injectionStatsText, minHeight: 300)
                            }
                            BlueButton(title: "🧹 清空", width: 82) {
                                app.injectionLogText = "处理日志将在这里显示..."
                                app.injectionPreviewText = "代码预览将在这里显示..."
                                app.injectionStatsText = "统计信息将在这里显示..."
                            }
                        }
                    }
                }
            }
            .padding(12)
        }
    }

    private func advancedToggle(_ label: String, _ binding: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            CfCheckbox(isOn: binding)
            Text(label).font(.system(size: 12.5))
        }
    }
}

// MARK: - 数据隐写

struct StegoPageView: View {
    @Bindable var app: AppState
    @State private var rightTab = "处理日志"
    var body: some View {
        HStack(spacing: 12) {
            ScrollOrStack {
            VStack(spacing: 12) {
                Panel(title: "📦 源文件", goldBorder: true) {
                    HStack(spacing: 8) {
                        DarkField(text: $app.stegoSourcePath, placeholder: "选择要隐写的文件（如 zip 包）...")
                        BlueButton(title: "浏览", width: 70) { app.browseStegoSource() }
                    }
                    Text(app.stegoSourcePath.isEmpty ? "未选择文件" : (app.stegoSourcePath as NSString).lastPathComponent)
                        .font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
                }
                Panel(title: "🖼 载体文件", goldBorder: true) {
                    HStack(spacing: 8) {
                        DarkField(text: $app.stegoCarrierDir, placeholder: "选择载体文件目录（包含图片、SVGA...）")
                        BlueButton(title: "浏览...", width: 76) {
                            if let p = app.pickDirectory(current: app.stegoCarrierDir) { app.stegoCarrierDir = p }
                        }
                        BlueButton(title: "扫描", width: 64) { app.scanStegoCarriers() }
                    }
                    Text("💡 提示：xcassets中的PNG/JPG会被打包到.car文件，隐写数据会丢失。推荐使用SVGA、JSON等不会被处理的文件。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color(red: 0.45, green: 0.28, blue: 0.05))
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(red: 0.96, green: 0.92, blue: 0.82))
                        .cornerRadius(6)
                    HStack(spacing: 0) {
                        headerCell("选择", 44)
                        headerCell("文件名", 150)
                        headerCell("类型", 56)
                        headerCell("安全等级", 66)
                        headerCell("大小", 60)
                        Spacer()
                    }
                    ScrollOrStack {
                        VStack(spacing: 2) {
                            ForEach(Array(app.stegoCarriers.enumerated()), id: \.offset) { idx, carrier in
                                HStack(spacing: 0) {
                                    CfCheckbox(isOn: Binding(get: { app.stegoCarriers[idx].selected }, set: { app.stegoCarriers[idx].selected = $0 }))
                                        .frame(width: 44, alignment: .leading)
                                    Text(carrier.fileName).font(.system(size: 12))
                                        .lineLimit(1).truncationMode(.middle).help(carrier.fileName)
                                        .frame(width: 150, alignment: .leading)
                                    Text(carrier.ext.uppercased()).font(.system(size: 12))
                                        .frame(width: 56, alignment: .leading)
                                    Text(carrier.safety)
                                        .font(.system(size: 12))
                                        .foregroundStyle(carrier.safety == "安全" ? Color.cfGreen : (carrier.safety == "风险" ? Color.cfRed : .orange))
                                        .frame(width: 66, alignment: .leading)
                                    Text("\(carrier.size / 1024) KB").font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
                                        .lineLimit(1).frame(width: 60, alignment: .leading)
                                    Spacer()
                                }
                            }
                            if app.stegoCarriers.isEmpty {
                                Text("选择目录后点「扫描」...")
                                    .font(.system(size: 12)).foregroundStyle(Color.cfSecondary).padding(.vertical, 10)
                            }
                        }
                    }
                    .frame(minHeight: 110)
                    ResponsiveToolbar {
                        Text("已选择 \(app.selectedCarrierCount) 个载体，总容量 \(app.selectedCarrierKB) KB")
                            .font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
                    } trailing: {
                        HStack(spacing: 8) {
                            BlueButton(title: "仅安全") { app.selectAllSafeCarriers() }
                            BlueButton(title: "全选") { app.selectAllCarriers() }
                            BlueButton(title: "全不选") { app.selectNoCarriers() }
                        }
                    }
                }
                Panel(title: "隐写设置", goldBorder: true) {
                    HStack(spacing: 10) {
                        Text("分片大小:").font(.system(size: 12.5))
                        MenuPicker(options: ConfutionConstants.stegoUIChunkSizes, selection: $app.stegoChunkSize, width: 150) { "\($0 / 1024) KB (\($0))" }
                        Text("版本:").font(.system(size: 12.5))
                        DarkField(text: $app.stegoVersion, width: 80)
                    }
                    HStack(spacing: 14) {
                        CfCheckbox(isOn: $app.stegoCompress)
                        Text("压缩数据（推荐）").font(.system(size: 12.5))
                        CfCheckbox(isOn: $app.stegoEncrypt)
                        Text("加密数据（推荐）").font(.system(size: 12.5))
                    }
                    HStack(spacing: 8) {
                        Text("密钥:").font(.system(size: 12.5))
                        DarkField(text: $app.stegoKey, placeholder: "留空自动生成（写入时会显示在处理日志）", secure: true)
                    }
                    HStack(spacing: 8) {
                        BlueButton(title: "开始隐写") { app.embedStego() }
                        BlueButton(title: "提取还原") { app.extractStego() }
                    }
                }
            }
            }
            .frame(width: 470)
            .clipped()
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    ForEach(["处理日志", "结果信息"], id: \.self) { tab in
                        Button { rightTab = tab } label: {
                            Text(tab).font(.system(size: 12))
                                .foregroundStyle(rightTab == tab ? Color.cfText : Color.cfSecondary)
                                .padding(.horizontal, 14).frame(height: 28)
                                .background(rightTab == tab ? Color.cfSelectedTab : Color.cfTab)
                                .cornerRadius(6)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                Panel(title: nil) {
                    if rightTab == "处理日志" {
                        ScrollTextBox(text: app.stegoLogText, minHeight: 320)
                    } else {
                        ScrollTextBox(text: app.stegoResultText, minHeight: 320)
                    }
                }
                Button {
                    app.stegoLogText = "处理日志将在这里显示..."
                } label: {
                    Text("清空日志").font(.system(size: 12.5)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 30)
                }
                .buttonStyle(.plain)
                .background(Color.cfAccent).cornerRadius(6)
            }
        }
        .padding(12)
    }

    private func headerCell(_ title: String, _ width: CGFloat) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.cfSecondary)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(width: width, alignment: .leading)
    }
}

// MARK: - Local agent list (shared by API 管理 panel and Settings page)

/// Installed agents first (selectable), then not-installed candidates
/// with install hints — so clicking「检测本机智能体」always shows the full
/// picture right under the button instead of an off-screen log line.
struct AgentListView: View {
    @Bindable var app: AppState
    var configurationSelection: String? = nil
    var onSelect: (DetectedAgent) -> Void = { _ in }

    private var selectedName: String { configurationSelection ?? app.selectedAgentName }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if app.agents.isEmpty {
                Text("尚未检测。点击上方「检测本机智能体」按钮开始检测。")
                    .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
            } else {
                let installed = app.agents.filter(\.isInstalled)
                let missing = app.agents.filter { !$0.isInstalled }
                if !installed.isEmpty {
                    Text("已安装（\(installed.count)）")
                        .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Color.cfAccent)
                    ForEach(installed) { agent in agentRow(agent) }
                } else {
                    Text("本机未检测到已安装的智能体——下方为可安装的候选与安装方法，或直接填写自定义命令。")
                        .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !missing.isEmpty {
                    Text("未安装（\(missing.count)）")
                        .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Color.cfSecondary)
                        .padding(.top, 3)
                    ForEach(missing) { agent in agentRow(agent) }
                }
            }
        }
    }

    private func agentRow(_ agent: DetectedAgent) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                guard agent.isInstalled else { return }
                if configurationSelection == nil { app.selectedAgentName = agent.name }
                onSelect(agent)
            } label: {
                Image(systemName: selectedName == agent.name ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selectedName == agent.name ? Color.cfAccent : Color.cfSecondary)
            }
            .buttonStyle(.plain)
            .disabled(!agent.isInstalled)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(agent.name).font(.system(size: 12.5, weight: .semibold))
                    Text(agent.transportDescription)
                        .font(.system(size: 11))
                        .foregroundStyle(agent.isInstalled ? Color.cfAccent : Color.cfSecondary)
                    if !agent.version.isEmpty {
                        Text(agent.version).font(.system(size: 11, design: .monospaced)).foregroundStyle(Color.cfSecondary)
                    }
                }
                Text(agent.statusText)
                    .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let p = agent.adapterPath ?? agent.cliPath {
                    Text(p).font(.system(size: 11, design: .monospaced)).foregroundStyle(Color.cfSecondary)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(selectedName == agent.name && agent.isInstalled ? Color.cfAccent.opacity(0.15) : Color.clear)
        .cornerRadius(6)
    }
}

// MARK: - Settings / Help

struct HelpPageView: View {
    @Bindable var app: AppState
    @State private var showsHandbook = false
    var body: some View {
        ScrollOrStack {
            VStack(alignment: .leading, spacing: 12) {
                Panel(title: "原版策略查阅") {
                    Text("集中整理已分析的重构、重命名、注入与隐写策略，包含参数、词表、原版函数地址和待验证边界。")
                        .font(.system(size: 12.5)).foregroundStyle(Color.cfSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("阅读策略手册") { showsHandbook = true }
                }
                helpPanel("深色 / 亮色模式", "在 Settings 页的「外观」里选深色、亮色或跟随系统，或点侧边栏底部的一键切换按钮。深色是原版默认主题；选择会保存在本机，下次打开自动恢复。")
                helpPanel("全量混淆", "选择源码目录后扫描 .m/.mm/.swift 文件（黑名单过滤可在高级设置调整），在执行控制页开始 AI 重构。所有通道先在临时工作区生成候选，校验并确认后再点「应用候选到文件」写入（自动备份）。")
                helpPanel("增量混淆", "填写基础提交（留空用 HEAD~1）后扫描变动，查看 Diff 并勾选要处理的文件，再开始混淆重构。")
                helpPanel("Flutter重构", "扫描 Dart 文件（跳过 ios/android/build 等目录与生成文件），上限默认 \(ConfutionConstants.flutterMaxInputTokensDefault) Token，按声明边界切分后走同一重构通道。")
                helpPanel("修改Pod名 / Swift类重命名 / OC方法名混淆", "先扫描再生成映射、验证、执行。Pod 支持添加前缀/后缀/替换部分字符三种智能命名；Swift 类名过滤长度≥7、全大写与系统类；OC 方法过滤 init/set/get/test/_ 前缀，替换为整词安全替换，回滚用同一映射反向执行。")
                helpPanel("代码注入混淆", "按注入比率（默认 30%）与复杂度（默认 3，1–5）向 .m/.mm 方法注入不透明谓词死代码；控制流平坦化仅在复杂度≥4 时生效。注入前请备份项目并编译验证。")
                helpPanel("数据隐写", "把任意文件压缩并 XOR 加密后按所选分片大小（默认 4 KB）均匀轮询写入载体文件末尾。xcassets 里的 PNG/JPG 会在打包时丢失，优先选用 SVGA/JSON。提取还原需要写入时相同的压缩/加密开关与密钥。")
                helpPanel("本机智能体（不用填 Key）", "原理与 Zed / Craft Anything / t3code 相同：拉起你电脑上已装好的智能体子进程，沿用它自己的登录与配置（如 ~/.codex/config.toml 的自定义端点）。Codex 没有官方登录、也没有 codex-acp 适配器时，会自动用 codex exec 直连；Claude Code 同理用 claude -p。OpenCode 自带 ACP 服务则走 ACP 协议。在设置中统一管理智能体、模型与推理档位；任务默认使用 Full access 并自动批准智能体请求。")
                helpPanel("本机模型", "支持 Ollama（127.0.0.1:11434）、LM Studio（127.0.0.1:1234）与本地 GGUF 文件（需要 llama-cli）。在设置的「本机模型」中可扫描常见目录的 .gguf、检测端点并把模型填入配置。")
            }
            .padding(12)
        }
        .sheet(isPresented: $showsHandbook) { RulesHandbookView() }
    }

    private func helpPanel(_ title: String, _ bodyText: String) -> some View {
        Panel(title: title) {
            Text(bodyText)
                .font(.system(size: 12.5)).foregroundStyle(Color.cfSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
