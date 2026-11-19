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
    }
}
