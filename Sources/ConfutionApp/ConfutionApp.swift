import SwiftUI

@main
struct ConfutionApp: App {
    @State private var model = WorkbenchModel()

    var body: some Scene {
        WindowGroup("Confution") {
            WorkbenchView(model: model)
                .frame(minWidth: 850, minHeight: 580)
        }
        .defaultSize(width: 1120, height: 760)
        .commands {
            CommandGroup(replacing: .help) {
                Button("Confution 帮助") { openWindow(id: "help") }
                    .keyboardShortcut("?", modifiers: .command)
            }
        }
        Window("Confution 帮助", id: "help") { WorkbenchHelpView() }
            .defaultSize(width: 720, height: 660)
    }
    @Environment(\.openWindow) private var openWindow
}
