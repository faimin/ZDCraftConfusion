import Darwin
import Foundation

/// Original CompilationProcessor @0x100e5d9c8 / @0x100e67b8c.
/// Serialize temporary source swaps even when separate tasks request validation.
actor ProjectCompilation {
    static let shared = ProjectCompilation()
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private let journalStore: CompilationJournalStore
    private var recoveryIssues: [String] = []

    init(journalRoot: URL? = nil) {
        journalStore = .init(root: journalRoot ?? CompilationJournalStore.defaultRoot)
    }

    /// Run on startup before offering validation. Conflicts keep their original
    /// bytes and paths in the journal and must be surfaced to the user.
    func recoverInterruptedValidations() async -> CompilationRecoveryReport {
        await acquire()
        defer { release() }
        let report = journalStore.recover()
        recoveryIssues = report.issues
        return report
    }

    private func recoveryFailure(detail: String, report: CompilationRecoveryReport) -> RefactorValidation.Result {
        if report.hasUnresolvedIssues { recoveryIssues = report.issues }
        return .init(accepted: false, detail: detail, recoveryIssues: recoveryIssues)
    }

    private var blockedByRecovery: RefactorValidation.Result? {
        guard !recoveryIssues.isEmpty else { return nil }
        return .init(accepted: false, detail: "存在未解决的编译恢复记录，请先恢复或处理冲突：" + recoveryIssues.joined(separator: "；"),
            recoveryIssues: recoveryIssues)
    }

    private func acquire() async {
        if busy { await withCheckedContinuation { waiters.append($0) } }
        else { busy = true }
    }
    private func release() {
        if waiters.isEmpty { busy = false }
        else { waiters.removeFirst().resume() }
    }

    nonisolated static func chooseScheme(_ schemes: [String], project: String) -> String {
        if schemes.contains("Debug") { return "Debug" }
        if schemes.contains("Release") { return "Release" }
        let name = project.lowercased()
        let nonPods = schemes.filter { !$0.hasPrefix("Pods-") }
        return nonPods.first(where: { $0.lowercased() == name })
            ?? nonPods.first(where: { !$0.contains("-") && $0.lowercased().contains(name) })
            ?? nonPods.first(where: { !$0.contains("-") }) ?? schemes.first ?? "Debug"
    }

    /// Flutter manager _run_dart_analyze @0x100b7b800: dart analyze,
    /// timeout 60 seconds. Missing executable is an explicit skipped check.
    func validateDart(code: String, file: SourceFileRef, root: String, executable: String? = nil) async -> RefactorValidation.Result {
        await acquire()
        defer { release() }
        if let blockedByRecovery { return blockedByRecovery }
        guard !Task.isCancelled else { return .init(accepted: false, detail: "Dart校验已取消") }
        guard let binary = executable ?? ProcessRunner.which("dart") else {
            return .init(accepted: true, detail: "未找到dart命令，按原版规则跳过分析；未验证Dart工程")
        }
        let source = URL(fileURLWithPath: file.absolutePath).standardizedFileURL.resolvingSymlinksInPath()
        let rootURL = URL(fileURLWithPath: root).standardizedFileURL.resolvingSymlinksInPath()
        guard source.path.hasPrefix(rootURL.path + "/") else { return .init(accepted: false, detail: "校验文件不在项目目录内") }
        let transaction: CompilationTransaction
        do {
            transaction = try journalStore.prepare(snapshots: [
                .init(source: source, original: try Data(contentsOf: source), candidate: Data(code.utf8))
            ])
        } catch {
            return recoveryFailure(detail: "无法暂存Dart代码：\(error.localizedDescription)", report: journalStore.recover())
        }
        do { try transaction.stage() }
        catch {
            let restoration = transaction.restore()
            return recoveryFailure(detail: "无法暂存Dart代码：\(error.localizedDescription)；" + restoration.issues.joined(separator: "；"), report: restoration)
        }
        let result = await ProcessRunner.run(executable: binary, arguments: ["analyze", source.path],
            workingDirectory: root, environment: ProcessRunner.augmentedEnvironment(), timeoutSeconds: 60)
        let restoration = transaction.restore()
        guard !restoration.hasUnresolvedIssues else {
            return recoveryFailure(detail: restoration.issues.joined(separator: "；"), report: restoration)
        }
        return .init(accepted: result.status == 0 && !Task.isCancelled,
            detail: result.status == 0 ? "Dart分析通过" : "Dart分析失败：\((result.stdout + result.stderr).prefix(1000))")
    }

    /// Automatic discovery first checks the selected directory, then its
    /// ancestors, then nested projects. Dependency/build folders never compete
    /// with the app's project. Ambiguity is surfaced instead of guessing.
    nonisolated static func discover(file: SourceFileRef, root: String,
                                    settings: BuildValidationSettings = .init()) throws -> ProjectBuildTarget? {
        let rootURL = canonical(root)
        if !settings.customCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var automatic = settings
            automatic.customCommand = ""
            let inferred = try? discover(file: file, root: root, settings: automatic)
            let inferredRoot = inferred.map { URL(fileURLWithPath: $0.workingDirectory) } ?? rootURL
            let directory = settings.workingDirectory.isEmpty ? inferredRoot : canonical(settings.workingDirectory, relativeTo: rootURL)
            try requireDirectory(directory)
            return .init(kind: .custom, projectPath: "", workingDirectory: directory.path)
        }
        if !settings.projectPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let chosen = canonical(settings.projectPath, relativeTo: rootURL)
            guard let target = target(at: chosen) else {
                throw APIClientError.other("指定路径不是可构建的 Xcode 工程或 Swift Package：\(chosen.path)")
            }
            return target
        }
        var directory = rootURL
        var searchRoot = rootURL
        let home = canonical(FileManager.default.homeDirectoryForCurrentUser.path)
        let sharedLocations = Set([home.path, canonical(home.appendingPathComponent("Documents").path).path,
            canonical(home.appendingPathComponent("Desktop").path).path, canonical(home.appendingPathComponent("Downloads").path).path,
            canonical(FileManager.default.temporaryDirectory.path).path,
            "/tmp", "/private/tmp", "/", "/Users", "/Volumes"])
        while true {
            // A neighbouring project in Documents or the temporary folder is
            // unrelated. Never borrow it just because the source lacks a build.
            if directory != rootURL && sharedLocations.contains(directory.path) { break }
            let targets = directTargets(in: directory)
            if let chosen = try choose(targets) { return chosen }
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent(".git").path) {
                searchRoot = directory
                break
            }
            let parent = canonical(directory.deletingLastPathComponent().path)
            if parent.path == directory.path { break }
            directory = parent
        }
        let excluded: Set<String> = ["Pods", "Carthage", "DerivedData", "build", "Build", "node_modules", ".build", ".git", ".swiftpm", ".confution-backups", ".confution-build"]
        guard let enumerator = FileManager.default.enumerator(at: searchRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) else { return nil }
        var nested: [ProjectBuildTarget] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true || excluded.contains(url.lastPathComponent) {
                enumerator.skipDescendants(); continue
            }
            let isBuildEntry = url.pathExtension == "xcworkspace" || url.pathExtension == "xcodeproj" || url.lastPathComponent == "Package.swift"
            if isBuildEntry, let candidate = target(at: url) {
                nested.append(candidate)
                // An Xcode project includes its own internal workspace. It is
                // not an independent build target. Packages may contain deps.
                if values?.isDirectory == true { enumerator.skipDescendants() }
            }
        }
        // Prefer a workspace over the project's peer xcodeproj in the same
        // directory, while preserving choices from independent directories.
        let workspaceDirectories = Set(nested.filter { $0.kind == .workspace }.map(\.workingDirectory))
        nested.removeAll { $0.kind == .project && workspaceDirectories.contains($0.workingDirectory) }
        let xcodeDirectories = Set(nested.filter { $0.kind == .workspace || $0.kind == .project }.map(\.workingDirectory))
        nested.removeAll { $0.kind == .swiftPackage && xcodeDirectories.contains($0.workingDirectory) }
        return try choose(nested)
    }

    nonisolated private static func canonical(_ path: String, relativeTo root: URL? = nil) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        let url = expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded)
            : (root ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)).appendingPathComponent(expanded)
        // Foundation can retain /var aliases while directory enumeration
        // reports /private/var. Compare real filesystem paths consistently.
        if let physical = realpath(url.path, nil) {
            defer { free(physical) }
            return URL(fileURLWithPath: String(cString: physical))
        }
        return url.standardizedFileURL.resolvingSymlinksInPath()
    }

    nonisolated private static func requireDirectory(_ directory: URL) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw APIClientError.other("构建工作目录不存在：\(directory.path)")
        }
    }

    nonisolated private static func target(at url: URL) -> ProjectBuildTarget? {
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) else { return nil }
        let kind: ProjectBuildTarget.Kind
        var path = url
        if directory.boolValue && url.pathExtension == "xcworkspace" { kind = .workspace }
        else if directory.boolValue && url.pathExtension == "xcodeproj" { kind = .project }
        else if !directory.boolValue && url.lastPathComponent == "Package.swift" { kind = .swiftPackage }
        else if directory.boolValue && FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
            kind = .swiftPackage; path = url.appendingPathComponent("Package.swift")
        } else { return nil }
        return .init(kind: kind, projectPath: path.path, workingDirectory: path.deletingLastPathComponent().path)
    }

    nonisolated private static func directTargets(in directory: URL) -> [ProjectBuildTarget] {
        let entries = ((try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: nil)) ?? []).sorted { $0.path < $1.path }
        let targets = entries.compactMap { target(at: $0) }
        let workspaces = targets.filter { $0.kind == .workspace }
        if !workspaces.isEmpty { return workspaces }
        let projects = targets.filter { $0.kind == .project }
        if !projects.isEmpty { return projects }
        return targets.filter { $0.kind == .swiftPackage && canonical(URL(fileURLWithPath: $0.projectPath).deletingLastPathComponent().path).path == canonical(directory.path).path }
    }

    nonisolated private static func choose(_ targets: [ProjectBuildTarget]) throws -> ProjectBuildTarget? {
        let unique = Dictionary(grouping: targets, by: \.projectPath).compactMap { $0.value.first }.sorted { $0.projectPath < $1.projectPath }
        guard unique.count < 2 else {
            throw APIClientError.other("发现多个构建工程，请在编译验证中指定工程：" + unique.map(\.projectPath).joined(separator: "、"))
        }
        return unique.first
    }

    private struct BuildPlan {
        let executable: String
        let arguments: [String]
        let workingDirectory: String
        let title: String
    }

    private func plan(target: ProjectBuildTarget, settings: BuildValidationSettings,
                      executable: String?) async throws -> BuildPlan {
        let directory = settings.workingDirectory.isEmpty ? target.workingDirectory
            : Self.canonical(settings.workingDirectory, relativeTo: URL(fileURLWithPath: target.workingDirectory)).path
        try Self.requireDirectory(URL(fileURLWithPath: directory))
        switch target.kind {
        case .custom:
            return .init(executable: "/bin/zsh", arguments: ["-c", settings.customCommand], workingDirectory: directory, title: "自定义构建")
        case .swiftPackage:
            return .init(executable: executable ?? ProcessRunner.which("swift") ?? "/usr/bin/swift",
                arguments: ["build", "--package-path", target.workingDirectory], workingDirectory: directory, title: "Swift Package 构建")
        case .workspace, .project:
            let binary = executable ?? ProcessRunner.which("xcodebuild") ?? "/usr/bin/xcodebuild"
            let projectArguments = [target.kind == .workspace ? "-workspace" : "-project", target.projectPath]
            var scheme = settings.scheme.trimmingCharacters(in: .whitespacesAndNewlines)
            if scheme.isEmpty {
                let listed = await ProcessRunner.run(executable: binary, arguments: projectArguments + ["-list", "-json"],
                    workingDirectory: directory, environment: ProcessRunner.augmentedEnvironment(), timeoutSeconds: 30)
                try Task.checkCancellation()
                let json = listed.stdout.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                let section = (json?["workspace"] ?? json?["project"]) as? [String: Any]
                let schemes = section?["schemes"] as? [String] ?? []
                scheme = Self.chooseScheme(schemes, project: URL(fileURLWithPath: target.projectPath).deletingPathExtension().lastPathComponent)
            }
            var destination = settings.destination.trimmingCharacters(in: .whitespacesAndNewlines)
            if destination.isEmpty {
                let shown = await ProcessRunner.run(executable: binary,
                    arguments: projectArguments + ["-scheme", scheme, "-showBuildSettings", "-json"],
                    workingDirectory: directory, environment: ProcessRunner.augmentedEnvironment(), timeoutSeconds: 30)
                try Task.checkCancellation()
                destination = Self.detectDestination(shown.stdout)
            }
            let derived = URL(fileURLWithPath: target.workingDirectory).appendingPathComponent(".confution-build").path
            var arguments = projectArguments + ["-scheme", scheme, "-configuration", "Debug"]
            if !destination.isEmpty { arguments += ["-destination", destination] }
            arguments += ["-derivedDataPath", derived, "-quiet", "COMPILER_INDEX_STORE_ENABLE=NO", "CODE_SIGNING_ALLOWED=NO", "build"]
            return .init(executable: binary, arguments: arguments, workingDirectory: directory,
                title: "Xcode 构建（\(scheme)\(destination.isEmpty ? "" : " · " + destination)）")
        }
    }

    nonisolated static func detectDestination(_ output: String) -> String {
        guard let data = output.data(using: .utf8),
              let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return "" }
        // Aggregate targets may omit a platform; find the first concrete target.
        for item in items {
            guard let buildSettings = item["buildSettings"] as? [String: Any] else { continue }
            let platforms = ((buildSettings["SUPPORTED_PLATFORMS"] as? String) ?? "").lowercased().split(separator: " ").map(String.init)
            let sdk = ((buildSettings["SDKROOT"] as? String) ?? "").lowercased()
            let available = Set(platforms + [sdk])
            for (platform, destination) in [("iphonesimulator", "generic/platform=iOS Simulator"),
                ("macosx", "generic/platform=macOS"), ("appletvsimulator", "generic/platform=tvOS Simulator"),
                ("watchsimulator", "generic/platform=watchOS Simulator"), ("xrsimulator", "generic/platform=visionOS Simulator"),
                ("iphoneos", "generic/platform=iOS"), ("appletvos", "generic/platform=tvOS"),
                ("watchos", "generic/platform=watchOS"), ("xros", "generic/platform=visionOS")] {
                if available.contains(platform) || sdk.contains(platform) { return destination }
            }
        }
        // Let xcodebuild choose its default when probing is unsupported. Never
        // invent an incompatible simulator SDK/destination pair.
        return ""
    }

    func validate(code: String, file: SourceFileRef, root: String, executable: String? = nil,
                  settings: BuildValidationSettings = .init()) async -> RefactorValidation.Result {
        await validateCandidates(candidates: [file.absolutePath: code], root: root, settings: settings, executable: executable)
    }

    /// Stage every candidate together for a real integration build, then restore
    /// all originals. This is also used for single-file generation checks.
    func validateCandidates(candidates: [String: String], root: String,
                            settings: BuildValidationSettings = .init(), executable: String? = nil) async -> RefactorValidation.Result {
        await acquire()
        defer { release() }
        if let blockedByRecovery { return blockedByRecovery }
        guard !Task.isCancelled else { return .init(accepted: false, detail: "编译校验已取消") }
        guard !candidates.isEmpty else { return .init(accepted: false, detail: "没有可编译验证的候选") }
        guard settings.performsBuildValidation else {
            return .init(accepted: true, detail: "完整编译验证已关闭：未查找工程或执行构建；结果未验证完整构建")
        }
        let rootURL = Self.canonical(root)
        let target: ProjectBuildTarget?
        let buildPlan: BuildPlan
        do {
            guard let first = candidates.keys.sorted().first else { return .init(accepted: false, detail: "没有候选") }
            let file = SourceFileRef(relativePath: URL(fileURLWithPath: first).lastPathComponent, absolutePath: first, size: 0)
            target = try Self.discover(file: file, root: root, settings: settings)
            guard let target else {
                return .init(accepted: !settings.requireBuild,
                    detail: settings.requireBuild
                        ? "未验证工程构建：未找到 Xcode 工程或 Package.swift；严格模式阻止接受，请指定工程或自定义构建命令"
                        : "未找到 Xcode 工程或 Package.swift，按原版规则跳过完整编译验证并继续；结果未验证完整构建")
            }
            buildPlan = try await plan(target: target, settings: settings, executable: executable)
            try Task.checkCancellation()
        } catch {
            return .init(accepted: false, detail: Task.isCancelled ? "编译校验已取消" : error.localizedDescription)
        }
        var snapshots: [CompilationSourceSnapshot] = []
        do {
            for path in candidates.keys.sorted() {
                let source = Self.canonical(path)
                guard source.path.hasPrefix(rootURL.path + "/"), let code = candidates[path] else {
                    throw APIClientError.other("校验文件不在项目目录内：\(path)")
                }
                snapshots.append(.init(source: source, original: try Data(contentsOf: source), candidate: Data(code.utf8)))
            }
        } catch { return .init(accepted: false, detail: "无法读取待校验源码：\(error.localizedDescription)") }
        let transaction: CompilationTransaction
        do {
            transaction = try journalStore.prepare(snapshots: snapshots)
        } catch {
            return recoveryFailure(detail: "无法保存编译恢复记录，未暂存候选：\(error.localizedDescription)", report: journalStore.recover())
        }
        do {
            try transaction.stage()
        } catch {
            let restoration = transaction.restore()
            return recoveryFailure(detail: "无法暂存待校验代码：\(error.localizedDescription)；" + restoration.issues.joined(separator: "；"), report: restoration)
        }
        let built = await ProcessRunner.run(executable: buildPlan.executable, arguments: buildPlan.arguments,
            workingDirectory: buildPlan.workingDirectory, environment: ProcessRunner.augmentedEnvironment(), timeoutSeconds: 3000)
        let restoration = transaction.restore()
        guard !restoration.hasUnresolvedIssues else {
            return recoveryFailure(detail: "恢复原始文件失败：" + restoration.issues.joined(separator: "；"), report: restoration)
        }
        guard !Task.isCancelled else { return .init(accepted: false, detail: "编译校验已取消，原始源码已恢复") }
        let verified = built.status == 0
        let diagnostic = (built.stderr + "\n" + built.stdout).trimmingCharacters(in: .whitespacesAndNewlines)
        return .init(accepted: verified,
            detail: verified ? "\(buildPlan.title)通过；已实际执行构建并恢复原始源码"
                : "\(buildPlan.title)失败（退出码 \(built.status)）：\(diagnostic.suffix(4000))",
            buildVerified: verified)
    }
}
