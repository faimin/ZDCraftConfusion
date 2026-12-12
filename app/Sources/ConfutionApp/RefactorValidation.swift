import Foundation

enum RefactorValidation {
    struct Result: Sendable {
        let accepted: Bool
        let detail: String
        let buildVerified: Bool

        init(accepted: Bool, detail: String, buildVerified: Bool = false) {
            self.accepted = accepted
            self.detail = detail
            self.buildVerified = buildVerified
        }
    }

    static func validate(code: String, file: SourceFileRef, root: String,
                         buildSettings: BuildValidationSettings = .init()) async -> Result {
        guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return Result(accepted: false, detail: "返回代码为空")
        }
        if file.absolutePath.hasSuffix(".dart") {
            let analysis = await ProjectCompilation.shared.validateDart(code: code, file: file, root: root)
            guard analysis.accepted else { return analysis }
            if !buildSettings.performsBuildValidation || !buildSettings.customCommand.isEmpty || !buildSettings.projectPath.isEmpty || buildSettings.requireBuild {
                return await ProjectCompilation.shared.validate(code: code, file: file, root: root, settings: buildSettings)
            }
            return analysis
        }
        // Original native manager _validate_and_write (0x100c30824) delegates
        // acceptance to the enabled compilation processor. A standalone parse
        // invented an extra failure gate, including when compilation is skipped.
        return await ProjectCompilation.shared.validate(code: code, file: file, root: root, settings: buildSettings)
    }
}
