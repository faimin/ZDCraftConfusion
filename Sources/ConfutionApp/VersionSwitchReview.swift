import Foundation
import ConfutionCore

/// Confirmation and displayed content share exactly the same renderer policy.
struct VersionSwitchReview {
    let message: String
    let canConfirm: Bool

    init(original: Data, replacement: Data) {
        do {
            switch try SourceTextDiff.render(original: original, target: replacement) {
            case .text(let text):
                message = text
                canConfirm = true
            case .unchanged:
                message = "内容未变化。"
                canConfirm = true
            case .binary:
                message = "非 UTF-8 文本或含 NUL，不能在此确认；请使用专用资源审阅流程。"
                canConfirm = false
            }
        } catch {
            message = "Diff 超过审阅限额或已取消，未完整呈现；不能确认应用。"
            canConfirm = false
        }
    }
}
