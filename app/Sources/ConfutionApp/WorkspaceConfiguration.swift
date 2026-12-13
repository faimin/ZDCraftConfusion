import Foundation

/// Versioned user choices only; excludes generated code, logs and scan results.
struct WorkspaceConfiguration: Codable {
    let version: Int
    var projectPath: String
    var resumeProgress: Bool
    var skipFiles: Int
    var blacklistRules: [String]
    var unprotectedDirs: [String]
    var codeSwitchUseMainDir: Bool
    var codeSwitchCustomDirectory: String
    var buildSettings: BuildValidationSettings?
    var candidateOutputUseMainDirectory: Bool?
    var candidateOutputDirectory: String?
    var apiConfigs: [APIConfig]
    var selectedConfigID: UUID?
    var activeConfigID: UUID?
    var selectedAgentName: String
    var permissionPolicy: String
    var customAgentCommand: String
    var llamaCLIPath: String
    var gitBaseCommit: String
    var gitStartIndex: Int
    var gitEndIndex: Int
    var gitForceRescan: Bool
    var flutterPath: String
    var flutterMaxInputTokens: Int
    var podProjectPath: String
    var podOnlyLocal: Bool
    var podShowRemote: Bool
    var podSmartStrategy: String
    var podSmartParameter: String
    var swiftPath: String
    var swiftPrefix: String
    var swiftStrategy: String
    var swiftWordListsDirectory: String?
    var ocPath: String
    var ocPrefix: String
    var ocFilterPrefixesText: String
    var injectionPath: String
    var injRatio: Int
    var injComplexity: Int
    var injPosition: String
    var injDeadCode: Bool
    var injFlatten: Bool
    var injRandomized: Bool
    var injProcessObjC: Bool
    var injFilterText: String
    var stegoSourcePath: String
    var stegoCarrierDir: String
    var stegoChunkSize: Int
    var stegoVersion: String
    var stegoCompress: Bool
    var stegoEncrypt: Bool
    var stegoKey: String

    @MainActor
    init(state: AppState) {
        version = 6
        projectPath = state.projectPath
        resumeProgress = state.resumeProgress
        skipFiles = state.skipFiles
        blacklistRules = state.blacklistRules
        unprotectedDirs = state.unprotectedDirs
        codeSwitchUseMainDir = state.codeSwitchUseMainDir
        codeSwitchCustomDirectory = state.codeSwitchCustomDirectory
        buildSettings = state.buildSettings
        candidateOutputUseMainDirectory = state.candidateOutputUseMainDirectory
        candidateOutputDirectory = state.candidateOutputDirectory
        apiConfigs = state.apiConfigs
        selectedConfigID = state.selectedConfigID
        activeConfigID = state.activeConfigID
        selectedAgentName = state.selectedAgentName
        permissionPolicy = state.permissionPolicy
        customAgentCommand = state.customAgentCommand
        llamaCLIPath = state.llamaCLIPath
        gitBaseCommit = state.gitBaseCommit
        gitStartIndex = state.gitStartIndex
        gitEndIndex = state.gitEndIndex
        gitForceRescan = state.gitForceRescan
        flutterPath = state.flutterPath
        flutterMaxInputTokens = state.flutterMaxInputTokens
        podProjectPath = state.podProjectPath
        podOnlyLocal = state.podOnlyLocal
        podShowRemote = state.podShowRemote
        podSmartStrategy = state.podSmartStrategy
        podSmartParameter = state.podSmartParameter
        swiftPath = state.swiftPath
        swiftPrefix = state.swiftPrefix
        swiftStrategy = state.swiftStrategy
        swiftWordListsDirectory = state.swiftWordListsDirectory
        ocPath = state.ocPath
        ocPrefix = state.ocPrefix
        ocFilterPrefixesText = state.ocFilterPrefixesText
        injectionPath = state.injectionPath
        injRatio = state.injRatio
        injComplexity = state.injComplexity
        injPosition = state.injPosition
        injDeadCode = state.injDeadCode
        injFlatten = state.injFlatten
        injRandomized = state.injRandomized
        injProcessObjC = state.injProcessObjC
        injFilterText = state.injFilterText
        stegoSourcePath = state.stegoSourcePath
        stegoCarrierDir = state.stegoCarrierDir
        stegoChunkSize = state.stegoChunkSize
        stegoVersion = state.stegoVersion
        stegoCompress = state.stegoCompress
        stegoEncrypt = state.stegoEncrypt
        stegoKey = state.stegoKey
    }

    @MainActor
    func restore(into state: AppState) {
        state.projectPath = projectPath
        state.resumeProgress = resumeProgress
        state.skipFiles = skipFiles
        state.blacklistRules = blacklistRules
        state.unprotectedDirs = unprotectedDirs
        state.codeSwitchUseMainDir = codeSwitchUseMainDir
        state.codeSwitchCustomDirectory = codeSwitchCustomDirectory
        if let buildSettings { state.buildSettings = buildSettings }
        state.candidateOutputUseMainDirectory = candidateOutputUseMainDirectory ?? true
        state.candidateOutputDirectory = candidateOutputDirectory ?? ""
        state.apiConfigs = apiConfigs.map { $0.migratingLegacyProvider() }
        state.selectedConfigID = selectedConfigID
        state.activeConfigID = version == 1 ? selectedConfigID : activeConfigID
        if version == 1 {
            // Preserve the old effective agent once, then stop consulting
            // the global Settings choice when a task runs.
            for index in state.apiConfigs.indices where state.apiConfigs[index].isLocalAgentProvider {
                if state.apiConfigs[index].agentName == nil { state.apiConfigs[index].agentName = selectedAgentName }
                if state.apiConfigs[index].agentCommand == nil { state.apiConfigs[index].agentCommand = customAgentCommand }
            }
        }
        state.selectedAgentName = selectedAgentName
        state.permissionPolicy = version >= 6 && ConfutionConstants.permissionPolicies.contains(permissionPolicy)
            ? permissionPolicy : "自动允许"
        state.customAgentCommand = customAgentCommand
        state.llamaCLIPath = llamaCLIPath
        state.gitBaseCommit = gitBaseCommit
        state.gitStartIndex = gitStartIndex
        state.gitEndIndex = gitEndIndex
        state.gitForceRescan = gitForceRescan
        state.flutterPath = flutterPath
        state.flutterMaxInputTokens = flutterMaxInputTokens
        state.podProjectPath = podProjectPath
        state.podOnlyLocal = podOnlyLocal
        state.podShowRemote = podShowRemote
        state.podSmartStrategy = podSmartStrategy
        state.podSmartParameter = podSmartParameter
        state.swiftPath = swiftPath
        state.swiftPrefix = swiftPrefix
        state.swiftStrategy = swiftStrategy
        state.swiftWordListsDirectory = swiftWordListsDirectory ?? ""
        state.ocPath = ocPath
        state.ocPrefix = ocPrefix
        state.ocFilterPrefixesText = ocFilterPrefixesText
        state.injectionPath = injectionPath
        state.injRatio = injRatio
        state.injComplexity = injComplexity
        state.injPosition = injPosition
        state.injDeadCode = injDeadCode
        state.injFlatten = injFlatten
        state.injRandomized = injRandomized
        state.injProcessObjC = injProcessObjC
        state.injFilterText = injFilterText
        state.stegoSourcePath = stegoSourcePath
        state.stegoCarrierDir = stegoCarrierDir
        state.stegoChunkSize = stegoChunkSize
        state.stegoVersion = stegoVersion
        state.stegoCompress = stegoCompress
        state.stegoEncrypt = stegoEncrypt
        state.stegoKey = stegoKey
    }
}
