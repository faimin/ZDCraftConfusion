import Foundation

enum RefactorValidation {
    struct Result: Sendable {
        let accepted: Bool
        let detail: String
        let buildVerified: Bool
        let recoveryIssues: [String]

        init(accepted: Bool, detail: String, buildVerified: Bool = false, recoveryIssues: [String] = []) {
            self.accepted = accepted
            self.detail = detail
            self.buildVerified = buildVerified
            self.recoveryIssues = recoveryIssues
        }
    }

    static func validate(code: String, file: SourceFileRef, root: String,
                         buildSettings: BuildValidationSettings = .init(),
                         compiler: ProjectCompilation = .shared) async -> Result {
        guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return Result(accepted: false, detail: "返回代码为空")
        }
        if file.absolutePath.hasSuffix(".dart") {
            let analysis = await compiler.validateDart(code: code, file: file, root: root)
            guard analysis.accepted else { return analysis }
            if !buildSettings.performsBuildValidation || !buildSettings.customCommand.isEmpty || !buildSettings.projectPath.isEmpty || buildSettings.requireBuild {
                return await compiler.validate(code: code, file: file, root: root, settings: buildSettings)
            }
            return analysis
        }
        // Original native manager _validate_and_write (0x100c30824) delegates
        // acceptance to the enabled compilation processor. A standalone parse
        // invented an extra failure gate, including when compilation is skipped.
        return await compiler.validate(code: code, file: file, root: root, settings: buildSettings)
    }
}
