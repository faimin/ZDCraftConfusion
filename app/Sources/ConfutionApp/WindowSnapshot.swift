import AppKit
import Combine
import SwiftUI

/// Captures the same native controls as a normal launch, without activating
/// the application or making the window key. Rendering continues off focus.
@MainActor
enum WindowSnapshot {
    static func save(state: AppState, to path: String, size: CGSize) throws {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        application.finishLaunching()
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Code Workbench · Modern Code Refactoring"
        switch state.themeMode {
        case .system: window.appearance = nil
        case .light: window.appearance = NSAppearance(named: .aqua)
        case .dark: window.appearance = NSAppearance(named: .darkAqua)
        }
        window.backgroundColor = NSColor(Color.cfBackground)
        // A hosting controller participates in native title-bar toolbar setup,
        // matching the normal SwiftUI window instead of a bare hosting view.
        let controller = NSHostingController(rootView: WorkbenchView(app: state))
        let host = controller.view
        window.contentViewController = controller
        window.toolbarStyle = .unified
        window.setContentSize(size)
        window.center()
        window.orderFront(nil)

        var frames = 0
        let timer = Timer.publish(every: 1.0 / 60.0, on: .main, in: .common)
            .autoconnect()
            .sink { _ in
                MainActor.assumeIsolated {
                    host.needsDisplay = true
                    host.layoutSubtreeIfNeeded()
                    window.displayIfNeeded()
                    frames += 1
                }
            }
        let deadline = Date().addingTimeInterval(15)
        while frames < 120 && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(1.0 / 120.0))
        }
        timer.cancel()
        defer { window.orderOut(nil); window.close() }
        guard frames >= 120 else { throw SnapshotError.frames }
        // The frame view includes the real macOS title bar, like the references.
        let view = host.superview ?? host
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw SnapshotError.bitmap
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw SnapshotError.bitmap
        }
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: url, options: .atomic)
    }

    private enum SnapshotError: Error {
        case frames
        case bitmap
    }
}
