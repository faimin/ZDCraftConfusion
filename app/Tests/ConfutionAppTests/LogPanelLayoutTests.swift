import AppKit
import SwiftUI
import Testing
@testable import ConfutionApp

@MainActor
private final class LogPanelMeasurement {
    var frame: CGRect = .zero
}

/// Uses real native scroll controls, with no visible window or screenshot substitutes.
@Test @MainActor func clearingLogsKeepsPanelAcrossWorkbenchWidth() {
    let state = AppState(detectAgents: false)
    let measurement = LogPanelMeasurement()
    let host = NSHostingView(rootView:
        VStack(spacing: 0) {
            Color.clear.frame(height: 200)
            LogPanelView(app: state)
                .onGeometryChange(for: CGRect.self) { geometry in
                    geometry.frame(in: .global)
                } action: { frame in
                    measurement.frame = frame
                }
        }
        .frame(width: 732, height: 350)
    )
    host.frame = NSRect(x: 0, y: 0, width: 732, height: 350)

    func settleLayout() {
        for _ in 0..<8 {
            host.needsLayout = true
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    settleLayout()
    let populated = measurement.frame
    #expect(abs(populated.width - 732) < 1)
    state.clearLogs()
    settleLayout()
    #expect(state.logs.isEmpty)
    #expect(abs(measurement.frame.width - populated.width) < 1)
    #expect(abs(measurement.frame.minX - populated.minX) < 1)
    #expect(abs(measurement.frame.height - populated.height) < 1)
    state.log("再次写入日志")
    settleLayout()
    #expect(abs(measurement.frame.width - 732) < 1)
}
