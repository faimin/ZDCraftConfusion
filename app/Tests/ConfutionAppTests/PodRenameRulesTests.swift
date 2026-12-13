import Foundation
import Testing
@testable import ConfutionApp

private struct PodRenameFixture {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("pod-rules-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func write(_ path: String, _ text: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func read(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path)
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

@Test func podRenameMovesLocalSourcesAndUpdatesActualReferences() throws {
    // Missing source/dependency edits must fail this fixture even if Podfile changes.
    let fixture = try PodRenameFixture()
    defer { fixture.remove() }
    try fixture.write("Podfile", """
    # pod 'Legacy', :path => './Local/Legacy'
    def app_pods
      pod 'Legacy', :path => './Local/Legacy' # keep Legacy comment
      pod 'Remote', '1.0'
    end
    """)
    try fixture.write("Local/Legacy/Legacy.podspec", """
    Pod::Spec.new do |s|
      s.name = 'Legacy'
      s.source_files = 'Legacy/**/*.{h,m}'
      s.prefix_header_file = 'Legacy/Legacy.pch'
    end
    """)
    try fixture.write("Local/Legacy/Legacy/Legacy.h", "#import <Legacy/Legacy.h>\n")
    try fixture.write("Local/Legacy/Legacy/Legacy.pch", "@import Legacy;\n#import \"Legacy-Swift.h\"\n")
    try fixture.write("Feature/Feature.podspec", """
    s.dependency 'Legacy/Subspec'
    s.prefix_header_contents = '#import <Legacy/Legacy.h>'
    """)
    try fixture.write("App/Use.swift", "import Legacy\nlet className = LegacyThing.self\n")
    try fixture.write("App/SwiftBind.m", "MDPBindSwiftService(Service, Legacy, Legacy);\nMDPBindGoto(Service, Legacy, Legacy);\n")
    try fixture.write("App.xcodeproj/project.pbxproj", "path = Local/Legacy/Legacy/Legacy.h;\n")
    try fixture.write("Pods/Remote/Keep.swift", "import Legacy\n")
    try fixture.write(".git/Keep.swift", "import Legacy\n")
    try fixture.write("Carthage/Keep.swift", "import Legacy\n")
    try fixture.write("Binary.framework/Keep.h", "@import Legacy;\n")
    let result = try PodRenameRules.execute(root: fixture.root.path, pods: [
        .init(name: "Legacy", type: "本地", pathOrVersion: "./Local/Legacy", newName: "Modern"),
        .init(name: "Remote", type: "远程", pathOrVersion: "1.0", selected: true, newName: "RenamedRemote")
    ])
    #expect(result.renamedPods == 1)
    #expect(!fixture.exists("Local/Legacy"))
    #expect(fixture.exists("Local/Modern/Modern/Modern.h"))
    #expect(fixture.exists("Local/Modern/Modern.podspec"))
    let podfile = try fixture.read("Podfile")
    #expect(podfile.contains("pod 'Modern', :path => './Local/Modern' # keep Legacy comment"))
    #expect(podfile.contains("# pod 'Legacy', :path => './Local/Legacy'"))
    #expect(podfile.contains("pod 'Remote', '1.0'"))
    #expect(try fixture.read("Local/Modern/Modern.podspec").contains("s.name = 'Modern'"))
    #expect(try fixture.read("Local/Modern/Modern.podspec").contains("'Modern/**/*.{h,m}'"))
    #expect(try fixture.read("Local/Modern/Modern/Modern.pch") == "@import Modern;\n#import \"Modern-Swift.h\"\n")
    #expect(try fixture.read("Feature/Feature.podspec").contains("s.dependency 'Modern/Subspec'"))
    #expect(try fixture.read("Feature/Feature.podspec").contains("<Modern/Modern.h>"))
    #expect(try fixture.read("App/Use.swift") == "import Modern\nlet className = LegacyThing.self\n")
    #expect(try fixture.read("App/SwiftBind.m") == "MDPBindSwiftService(Service, Legacy, Modern);\nMDPBindGoto(Service, Legacy, Modern);\n")
    #expect(try fixture.read("App.xcodeproj/project.pbxproj").contains("Local/Modern/Modern/Modern.h"))
    for path in ["Pods/Remote/Keep.swift", ".git/Keep.swift", "Carthage/Keep.swift"] {
        #expect(try fixture.read(path) == "import Legacy\n")
    }
    #expect(try fixture.read("Binary.framework/Keep.h") == "@import Legacy;\n")
    let backup = try #require(result.backupDirectory)
    #expect(FileManager.default.fileExists(atPath: backup))
    #expect(!result.changedFiles.isEmpty)
    for file in result.changedFiles { #expect(FileManager.default.fileExists(atPath: file)) }
}

@Test func podRenameLeavesManuallySelectedRemotePodsUntouched() throws {
    let fixture = try PodRenameFixture()
    defer { fixture.remove() }
    try fixture.write("Podfile", "pod 'Remote'\n")
    try fixture.write("Pods/Remote/Source.swift", "import Remote\n")
    let result = try PodRenameRules.execute(root: fixture.root.path, pods: [
        .init(name: "Remote", type: "远程", pathOrVersion: "", selected: true, newName: "Other")
    ])
    #expect(result.renamedPods == 0)
    #expect(result.backupDirectory == nil)
    #expect(try fixture.read("Podfile") == "pod 'Remote'\n")
    #expect(try fixture.read("Pods/Remote/Source.swift") == "import Remote\n")
    #expect(!fixture.exists("Pods/Other"))
}

@Test func podRenameRejectsAllCollisionsBeforeChangingAnyFile() throws {
    let fixture = try PodRenameFixture()
    defer { fixture.remove() }
    try fixture.write("Podfile", "pod 'Legacy', :path => 'Local/Legacy'\n")
    try fixture.write("Local/Legacy/Legacy.h", "@import Legacy;\n")
    try fixture.write("Local/Modern/Keep.h", "keep me\n")
    #expect(throws: (any Error).self) {
        try PodRenameRules.execute(root: fixture.root.path, pods: [
            .init(name: "Legacy", type: "本地", pathOrVersion: "Local/Legacy", newName: "Modern")
        ])
    }
    #expect(try fixture.read("Podfile") == "pod 'Legacy', :path => 'Local/Legacy'\n")
    #expect(try fixture.read("Local/Legacy/Legacy.h") == "@import Legacy;\n")
    #expect(try fixture.read("Local/Modern/Keep.h") == "keep me\n")
}

@Test func podRenameRejectsNestedFilenameCollisionAndMissingSource() throws {
    let fixture = try PodRenameFixture()
    defer { fixture.remove() }
    try fixture.write("Podfile", "pod 'Legacy', :path => 'Local/Legacy'\n")
    try fixture.write("Local/Legacy/Legacy.h", "old\n")
    try fixture.write("Local/Legacy/Modern.h", "existing\n")
    #expect(throws: (any Error).self) {
        try PodRenameRules.execute(root: fixture.root.path, pods: [
            .init(name: "Legacy", type: "本地", pathOrVersion: "Local/Legacy", newName: "Modern")
        ])
    }
    #expect(try fixture.read("Local/Legacy/Legacy.h") == "old\n")
    #expect(try fixture.read("Local/Legacy/Modern.h") == "existing\n")
    #expect(throws: (any Error).self) {
        try PodRenameRules.execute(root: fixture.root.path, pods: [
            .init(name: "Missing", type: "本地", pathOrVersion: "Local/Missing", newName: "Other")
        ])
    }
    #expect(try fixture.read("Podfile") == "pod 'Legacy', :path => 'Local/Legacy'\n")
}

@Test func podRenameUsesExternalSiblingAndPreservesBinaryResources() throws {
    let fixture = try PodRenameFixture()
    defer { fixture.remove() }
    try fixture.write("Project/Podfile", "pod 'Legacy', :path => '../Vendor/Legacy'\n")
    try fixture.write("Vendor/Legacy/Legacy.swift", "import Legacy\n")
    let binary = Data([0xff, 0, 0xfe, 0x4c])
    try binary.write(to: fixture.root.appendingPathComponent("Vendor/Legacy/Icon.png"))
    let result = try PodRenameRules.execute(root: fixture.root.appendingPathComponent("Project").path, pods: [
        .init(name: "Legacy", type: "本地", pathOrVersion: "../Vendor/Legacy", newName: "Modern")
    ])
    #expect(result.renamedPods == 1)
    #expect(fixture.exists("Vendor/Modern/Modern.swift"))
    #expect(try fixture.read("Project/Podfile") == "pod 'Modern', :path => '../Vendor/Modern'\n")
    #expect(try Data(contentsOf: fixture.root.appendingPathComponent("Vendor/Modern/Icon.png")) == binary)
    #expect(!fixture.exists("Project/Pods/Modern"))
}

@Test func podRenameRejectsNamesAlreadyUsedByRemoteDeclarations() throws {
    let fixture = try PodRenameFixture()
    defer { fixture.remove() }
    try fixture.write("Podfile", "pod 'Legacy', :path => 'Local/Legacy'\npod 'Remote'\n")
    try fixture.write("Local/Legacy/Legacy.swift", "import Legacy\n")
    #expect(throws: (any Error).self) {
        try PodRenameRules.execute(root: fixture.root.path, pods: [
            .init(name: "Legacy", type: "本地", pathOrVersion: "Local/Legacy", newName: "Remote"),
            .init(name: "Remote", type: "远程", pathOrVersion: "", newName: "Remote")
        ])
    }
    #expect(try fixture.read("Local/Legacy/Legacy.swift") == "import Legacy\n")
}

@Test func podRenameRestoresEarlierWritesAndMovesWhenLaterMoveFails() throws {
    let fixture = try PodRenameFixture()
    defer { fixture.remove() }
    let podfile = "pod 'Legacy', :path => 'Local/Legacy'\n"
    try fixture.write("Podfile", podfile)
    try fixture.write("Local/Legacy/Legacy.swift", "import Legacy\n")
    try fixture.write("Pods/Legacy/Legacy.swift", "import Legacy\n")
    let installedParent = fixture.root.appendingPathComponent("Pods")
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: installedParent.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: installedParent.path) }
    var failed = false
    do {
        _ = try PodRenameRules.execute(root: fixture.root.path, pods: [
            .init(name: "Legacy", type: "本地", pathOrVersion: "Local/Legacy", newName: "Modern")
        ])
    } catch let error as PodRenameRules.RenameError {
        failed = true
        #expect(error.localizedDescription.contains("备份"))
        #expect(!error.localizedDescription.contains("恢复失败"))
    }
    #expect(failed)
    #expect(try fixture.read("Podfile") == podfile)
    #expect(try fixture.read("Local/Legacy/Legacy.swift") == "import Legacy\n")
    #expect(try fixture.read("Pods/Legacy/Legacy.swift") == "import Legacy\n")
    #expect(!fixture.exists("Local/Modern"))
    #expect(!fixture.exists("Pods/Modern"))
}

@Test func podRenameReplacesNamesInsideSourceBasenamesButOnlyExactDirectoryNames() throws {
    let fixture = try PodRenameFixture()
    defer { fixture.remove() }
    try fixture.write("Podfile", "pod 'Legacy', :path => 'Local/Legacy'\n")
    try fixture.write("Local/Legacy/LegacyHelpers/LegacyService.hpp", "#include \"LegacyService.hpp\"\n")
    _ = try PodRenameRules.execute(root: fixture.root.path, pods: [
        .init(name: "Legacy", type: "本地", pathOrVersion: "Local/Legacy", newName: "Modern")
    ])
    #expect(fixture.exists("Local/Modern/LegacyHelpers/ModernService.hpp"))
    #expect(try fixture.read("Local/Modern/LegacyHelpers/ModernService.hpp") == "#include \"ModernService.hpp\"\n")
    #expect(!fixture.exists("Local/Modern/ModernHelpers"))
}

@Test func podRenameUpdatesProjectReferencesToRenamedSourceBasenames() throws {
    let fixture = try PodRenameFixture()
    defer { fixture.remove() }
    try fixture.write("Podfile", "pod 'Legacy', :path => 'Local/Legacy'\n")
    try fixture.write("Local/Legacy/LegacyClient.m", "@implementation LegacyClient\n@end\n")
    try fixture.write("Local/Legacy/LegacyClient.h", "@interface LegacyClient\n@end\n")
    try fixture.write("App.xcodeproj/project.pbxproj", "path = LegacyClient.m;\npath = \"Local/Legacy/LegacyClient.m\";\n")
    try fixture.write("Config/Debug.xcconfig", "MODULEMAP_FILE = $(SRCROOT)/Local/Legacy/LegacyClient.h\nPRODUCT_MODULE_NAME = Legacy\n")
    _ = try PodRenameRules.execute(root: fixture.root.path, pods: [
        .init(name: "Legacy", type: "本地", pathOrVersion: "Local/Legacy", newName: "Modern")
    ])
    #expect(try fixture.read("App.xcodeproj/project.pbxproj") == "path = ModernClient.m;\npath = \"Local/Modern/ModernClient.m\";\n")
    #expect(try fixture.read("Config/Debug.xcconfig") == "MODULEMAP_FILE = $(SRCROOT)/Local/Modern/ModernClient.h\nPRODUCT_MODULE_NAME = Modern\n")
    #expect(try fixture.read("Local/Modern/ModernClient.m") == "@implementation LegacyClient\n@end\n")
}

@Test func podRenameRewritesOnlyPathsThatActuallyMove() throws {
    let fixture = try PodRenameFixture(); defer { fixture.remove() }
    try fixture.write("Podfile", "pod 'Legacy', :path => 'Local/LegacyKit'\n")
    try fixture.write("Local/LegacyKit/Legacy.swift", "import Legacy\n")
    try fixture.write("App/LegacyApp.swift", "import Legacy\n")
    try fixture.write("App.xcodeproj/project.pbxproj", "path = App/LegacyApp.swift;\npath = Local/LegacyKit/Legacy.swift;\n")
    _ = try PodRenameRules.execute(root: fixture.root.path, pods: [
        .init(name: "Legacy", type: "本地", pathOrVersion: "Local/LegacyKit", newName: "Modern")
    ])
    #expect(fixture.exists("App/LegacyApp.swift"))
    #expect(fixture.exists("Local/ModernKit/Modern.swift"))
    let projectReferences = try fixture.read("App.xcodeproj/project.pbxproj")
    #expect(projectReferences == "path = App/LegacyApp.swift;\npath = Local/ModernKit/Modern.swift;\n")
}

@Test func podRenameUpdatesQuotedPathsWithSpaces() throws {
    let fixture = try PodRenameFixture(); defer { fixture.remove() }
    try fixture.write("Podfile", "pod 'Legacy', :path => 'Local/Legacy Kit'\n")
    try fixture.write("Local/Legacy Kit/Legacy.swift", "import Legacy\n")
    try fixture.write("App.xcodeproj/project.pbxproj", "path = \"Local/Legacy Kit/Legacy.swift\";\n")
    _ = try PodRenameRules.execute(root: fixture.root.path, pods: [
        .init(name: "Legacy", type: "本地", pathOrVersion: "Local/Legacy Kit", newName: "Modern")
    ])
    let references = try fixture.read("App.xcodeproj/project.pbxproj")
    #expect(references == "path = \"Local/Modern Kit/Modern.swift\";\n")
}

@Test func podRenameDoesNotTreatUnresolvedProjectGroupNamesAsModules() throws {
    let fixture = try PodRenameFixture(); defer { fixture.remove() }
    try fixture.write("Podfile", "pod 'Legacy', :path => 'Local/Legacy'\n")
    try fixture.write("Local/Legacy/Legacy.swift", "import Legacy\n")
    try fixture.write("App/Legacy/Feature.swift", "import Legacy\n")
    try fixture.write("App.xcodeproj/project.pbxproj", "path = Legacy;\nPRODUCT_MODULE_NAME = Legacy;\n")
    _ = try PodRenameRules.execute(root: fixture.root.path, pods: [
        .init(name: "Legacy", type: "本地", pathOrVersion: "Local/Legacy", newName: "Modern")
    ])
    let references = try fixture.read("App.xcodeproj/project.pbxproj")
    #expect(references == "path = Legacy;\nPRODUCT_MODULE_NAME = Modern;\n")
    #expect(fixture.exists("App/Legacy/Feature.swift"))
}

@Test func podRenameResolvesNestedProjectGroupsWithoutChangingUnrelatedGroups() throws {
    let fixture = try PodRenameFixture(); defer { fixture.remove() }
    try fixture.write("Podfile", "pod 'Legacy', :path => 'Local/Legacy'\n")
    try fixture.write("Local/Legacy/Legacy.swift", "import Legacy\n")
    try fixture.write("App/Legacy/Legacy.swift", "import Legacy\n")
    let project = """
    // !$*UTF8*$!
    {
        archiveVersion = 1;
        objectVersion = 56;
        objects = {
            PROJECT = { isa = PBXProject; mainGroup = ROOT; };
            ROOT = { isa = PBXGroup; children = (LOCAL, APP); sourceTree = "<group>"; };
            LOCAL = { isa = PBXGroup; children = (POD); path = Local; sourceTree = "<group>"; };
            POD /* Legacy */ = { isa = PBXGroup; children = (SOURCE); path = Legacy; sourceTree = "<group>"; };
            SOURCE = { isa = PBXFileReference; path = "Legacy.swift"; sourceTree = "<group>"; };
            APP = { isa = PBXGroup; children = (OTHER); path = App; sourceTree = "<group>"; };
            OTHER = { isa = PBXGroup; children = (UNCHANGED); path = Legacy; sourceTree = "<group>"; };
            UNCHANGED = { isa = PBXFileReference; path = "Legacy.swift"; sourceTree = "<group>"; };
        };
        rootObject = PROJECT;
    }
    """
    try fixture.write("App.xcodeproj/project.pbxproj", project)
    _ = try PodRenameRules.execute(root: fixture.root.path, pods: [
        .init(name: "Legacy", type: "本地", pathOrVersion: "Local/Legacy", newName: "Modern")
    ])
    let expected = project
        .replacingOccurrences(of: "POD /* Legacy */ = { isa = PBXGroup; children = (SOURCE); path = Legacy;", with: "POD /* Legacy */ = { isa = PBXGroup; children = (SOURCE); path = Modern;")
        .replacingOccurrences(of: "SOURCE = { isa = PBXFileReference; path = \"Legacy.swift\";", with: "SOURCE = { isa = PBXFileReference; path = \"Modern.swift\";")
    #expect(try fixture.read("App.xcodeproj/project.pbxproj") == expected)
    #expect(fixture.exists("Local/Modern/Modern.swift"))
    #expect(fixture.exists("App/Legacy/Legacy.swift"))
}

@Test func podRenameUsesContainingXcodeProjectRootAndPreservesUnmovedPathSpelling() throws {
    let fixture = try PodRenameFixture(); defer { fixture.remove() }
    try fixture.write("Podfile", "pod 'Legacy', :path => 'Project/Local/Legacy'\n")
    try fixture.write("Project/Local/Legacy/Legacy.swift", "import Legacy\n")
    try fixture.write("Project/App/Feature.swift", "let feature = true\n")
    let project = """
    {
        objects = {
            PROJECT = { isa = PBXProject; mainGroup = ROOT; };
            ROOT = { isa = PBXGroup; children = (VIRTUAL, APP, SDK); sourceTree = "<group>"; };
            VIRTUAL = { isa = PBXGroup; name = Dependencies; children = (LOCAL); sourceTree = "<group>"; };
            LOCAL = { isa = PBXGroup; children = (POD); path = Local; sourceTree = SOURCE_ROOT; };
            POD = { isa = PBXGroup; children = (SOURCE); path = Legacy; sourceTree = "<group>"; };
            SOURCE = { isa = PBXFileReference; path = Legacy.swift; sourceTree = "<group>"; };
            APP = { isa = PBXGroup; path = "App/../App"; sourceTree = "<group>"; };
            SDK = { isa = PBXFileReference; path = Legacy.swift; sourceTree = SDKROOT; };
        };
        rootObject = PROJECT;
    }
    """
    try fixture.write("Project/App.xcodeproj/project.pbxproj", project)
    _ = try PodRenameRules.execute(root: fixture.root.path, pods: [
        .init(name: "Legacy", type: "本地", pathOrVersion: "Project/Local/Legacy", newName: "Modern")
    ])
    let expected = project
        .replacingOccurrences(of: "children = (SOURCE); path = Legacy;", with: "children = (SOURCE); path = Modern;")
        .replacingOccurrences(of: "SOURCE = { isa = PBXFileReference; path = Legacy.swift;", with: "SOURCE = { isa = PBXFileReference; path = Modern.swift;")
    #expect(try fixture.read("Project/App.xcodeproj/project.pbxproj") == expected)
    #expect(fixture.exists("Project/Local/Modern/Modern.swift"))
}
