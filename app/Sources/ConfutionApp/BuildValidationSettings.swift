import Foundation

/// Rebuild extension: explicit build choices when the selected source directory
/// is not an Xcode project root. Empty fields keep automatic discovery.
struct BuildValidationSettings: Codable, Sendable, Equatable {
    var projectPath = ""
    var scheme = ""
    var destination = ""
    var customCommand = ""
    var workingDirectory = ""
    // Original rule: attempt compilation, but accept a clearly unverified
    // candidate when no project/build command exists. Strict mode is optional.
    var performsBuildValidation = true
    var requireBuild = false

    init() {}

    private enum CodingKeys: String, CodingKey {
        case projectPath, scheme, destination, customCommand, workingDirectory
        case performsBuildValidation, requireBuild
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        projectPath = try values.decodeIfPresent(String.self, forKey: .projectPath) ?? ""
        scheme = try values.decodeIfPresent(String.self, forKey: .scheme) ?? ""
        destination = try values.decodeIfPresent(String.self, forKey: .destination) ?? ""
        customCommand = try values.decodeIfPresent(String.self, forKey: .customCommand) ?? ""
        workingDirectory = try values.decodeIfPresent(String.self, forKey: .workingDirectory) ?? ""
        let savedSwitch = try values.decodeIfPresent(Bool.self, forKey: .performsBuildValidation)
        performsBuildValidation = savedSwitch ?? true
        // Versions before this switch used an app-forced strict default.
        // Migrate once to the requested original rule; newer explicit choices persist.
        requireBuild = savedSwitch == nil ? false : (try values.decodeIfPresent(Bool.self, forKey: .requireBuild) ?? false)
    }
}

struct ProjectBuildTarget: Sendable, Equatable {
    enum Kind: String, Sendable { case workspace, project, swiftPackage, custom }
    let kind: Kind
    let projectPath: String
    let workingDirectory: String
    var title: String {
        switch kind {
        case .workspace, .project: return URL(fileURLWithPath: projectPath).lastPathComponent
        case .swiftPackage: return "Swift Package"
        case .custom: return "自定义构建"
        }
    }
}
