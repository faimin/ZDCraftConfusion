import Foundation
import Testing
@testable import ConfutionApp

@MainActor
@Test func podRenameIntegrationRejectsNameOfUnselectedRemoteDependency() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("pod-collision-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root.appendingPathComponent("Legacy"), withIntermediateDirectories: true)
    let original = "pod 'Legacy', :path => './Legacy'\npod 'Remote', '~> 1.0'"
    let podfile = root.appendingPathComponent("Podfile")
    try original.write(to: podfile, atomically: true, encoding: .utf8)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.podProjectPath = root.path
    state.pods = [
        PodScanner.PodInfo(name: "Legacy", type: "本地", pathOrVersion: "./Legacy", selected: true, newName: "Remote"),
        PodScanner.PodInfo(name: "Remote", type: "远程", pathOrVersion: "~> 1.0", selected: false)
    ]
    state.executePodRename()
    while state.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    #expect(try String(contentsOf: podfile, encoding: .utf8) == original)
    #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Legacy").path))
}

@Test func renameGenerationTerminatesWhenItsStrategyPoolIsExhausted() {
    var calls = 0
    let name = SwiftRenameRules.uniqueGeneratedName(reserved: ["DataHelper", "DataHelper1"]) {
        calls += 1
        return "DataHelper"
    }
    #expect(name == "DataHelper2")
    #expect(calls <= 32)
}

@Test func renameProtectionHandlesAttachedPointerStarsAndCustomAccessors() {
    let names = MethodRenameRules.protectedMethods(in: [(text: """
        @property(nonatomic, readonly, getter=displayTitle) NSString *title;
        @property(nonatomic, setter=changeValue:) id value;
        IBOutlet UILabel *caption;
        - (NSString *)title;
        """, filePath: "Feature.h")])
    for name in ["title", "setTitle", "displayTitle", "value", "setValue", "changeValue", "caption"] {
        #expect(names.contains(name))
    }
}

@MainActor
@Test func renameIntegrationProtectsPropertiesAndUpdatesHeadersAlongsideImplementations() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("rename-integration-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let header = root.appendingPathComponent("Feature.h")
    let source = root.appendingPathComponent("Feature.m")
    try "@property (nonatomic) int title;\n- (void)doWork;".write(to: header, atomically: true, encoding: .utf8)
    try "- (void)doWork { [self doWork]; self.title = 1; }".write(to: source, atomically: true, encoding: .utf8)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.ocPath = root.path
    state.applyOCMapping(mappings: [NameMapping(oldName: "doWork", newName: "method42"), NameMapping(oldName: "title", newName: "unsafe")])
    while state.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    #expect(try String(contentsOf: header, encoding: .utf8).contains("- (void)method42;"))
    let changed = try String(contentsOf: source, encoding: .utf8)
    #expect(changed.contains("[self method42]"))
    #expect(changed.contains("self.title"))
    #expect(FileManager.default.fileExists(atPath: header.path + ConfutionConstants.backupSuffix))
}

@MainActor
@Test func renameIntegrationPreservesSwiftImportWhenApplyingMapping() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("swift-rename-integration-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("Feature.swift")
    try "import OriginalClass\nclass OriginalClass {}".write(to: file, atomically: true, encoding: .utf8)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.swiftPath = root.path
    state.swiftMapping = [NameMapping(oldName: "OriginalClass", newName: "RenamedClass")]
    state.applySwiftRename()
    while state.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    #expect(try String(contentsOf: file, encoding: .utf8) == "import OriginalClass\nclass RenamedClass {}")
}

@Test func renameRulesSwiftClassReplacementSkipsImportLinesAndUsesLongestNamesFirst() {
    let text = """
    import OriginalClass
      #import "OriginalClass.h"
    @import OriginalClass;
    class OriginalClass {}
    let x: OriginalClass
    let y: OriginalClassSuffix
    let label = "OriginalClass"
    // OriginalClass
    """
    let expected = """
    import OriginalClass
      #import "OriginalClass.h"
    @import OriginalClass;
    class Short {}
    let x: Short
    let y: OriginalClassSuffix
    let label = "Short"
    // Short
    """
    #expect(SwiftRenameRules.replaceClassNames(in: text, mapping: ["OriginalClass": "Short"]) == expected)
    // The original performs sequential regex substitutions, longest name first.
    #expect(SwiftRenameRules.replaceClassNames(in: "LongOriginal Other", mapping: ["Other": "LongOriginal", "LongOriginal": "Short"]) == "Short LongOriginal")
}

@Test func renameRulesSwiftSourceKittenNamesPreserveUncasedIdentifiersAndNestedTypes() {
    let structure: [String: Any] = ["key.substructure": [
        ["key.kind": "source.lang.swift.decl.class", "key.name": "OriginalClass"],
        ["key.kind": "source.lang.swift.decl.struct", "key.name": "中文类型名字测试"],
        ["key.kind": "source.lang.swift.decl.class", "key.name": "ALLCAPS"],
        ["key.kind": "source.lang.swift.decl.struct", "key.name": "Short"],
        ["key.kind": "source.lang.swift.decl.enum", "key.name": "IgnoredEnum",
         "key.substructure": [["key.kind": "source.lang.swift.decl.class", "key.name": "NestedClass"]]]
    ]]
    #expect(SwiftRenameRules.classNames(in: structure, minLength: 7) == [
        "OriginalClass", "中文类型名字测试", "NestedClass"
    ])
}

@Test func renameRulesSwiftUsesScalarLengthAndPythonUppercaseSemantics() {
    let structure: [[String: Any]] = [
        ["key.kind": "source.lang.swift.decl.struct", "key.name": "abcdéf"],
        ["key.kind": "source.lang.swift.decl.class", "key.name": "ABC_123"],
        ["key.kind": "source.lang.swift.decl.struct", "key.name": "1234567"]
    ]
    #expect(SwiftRenameRules.classNames(in: structure, minLength: 7) == ["abcdéf", "1234567"])
}

@Test func renameRulesSwiftSystemNamesUseExactNamesAndPrefixRemainderHeuristic() {
    #expect(SwiftRenameRules.isSystemClass("SDWebImage"))
    #expect(SwiftRenameRules.isSystemClass("Codable"))
    #expect(SwiftRenameRules.isSystemClass("UIViewController"))
    #expect(SwiftRenameRules.isSystemClass("NSCustomView"))
    #expect(SwiftRenameRules.isSystemClass("SwiftCustomThing"))
    #expect(SwiftRenameRules.isSystemClass("SCNcustomThing"))
    #expect(!SwiftRenameRules.isSystemClass("NSCustomThing"))
    #expect(!SwiftRenameRules.isSystemClass("NSviewController"))
    #expect(!SwiftRenameRules.isSystemClass("UI"))
    #expect(!SwiftRenameRules.isSystemClass("MyCustomView"))
}

@Test func renameRulesObjCReplacesOnlyOriginalMethodContexts() {
    let text = """
    - (void)doWork:(id)value;
    [self doWork:value];
    [[self target] doWork];
    target.doWork;
    target.doWork:other;
    @selector(doWork:)
    NSSelectorFromString(@"doWork:")
    NSString *label = @"doWork";
    // doWork
    int doWork = 1;
    [self doWorker];
    """
    let expected = """
    - (void)method42:(id)value;
    [self method42:value];
    [[self target] method42];
    target.method42;
    target.doWork:other;
    @selector(method42:)
    NSSelectorFromString(@"method42:")
    NSString *label = @"doWork";
    // doWork
    int doWork = 1;
    [self doWorker];
    """
    #expect(MethodRenameRules.safeReplace(in: text, original: "doWork", replacement: "method42", filePath: "Example.m") == expected)
}

@Test func renameRulesSwiftMethodContextsAndUnsupportedExtensions() {
    let text = """
    func doWork(_ value: Int) {}
    self.doWork(1)
    doWork(1)
    #selector(Type.doWork(_:))
    let label = "doWork"
    let doWork = 1
    doWorker(1)
    """
    let expected = """
    func method42(_ value: Int) {}
    self.method42(1)
    method42(1)
    #selector(Type.method42(_:))
    let label = "doWork"
    let doWork = 1
    doWorker(1)
    """
    #expect(MethodRenameRules.safeReplace(in: text, original: "doWork", replacement: "method42", filePath: "Example.swift") == expected)
    #expect(MethodRenameRules.safeReplace(in: text, original: "doWork", replacement: "method42", filePath: "Example.pch") == text)
}

@Test func renameRulesPreservesReplacementLiteralsAndHandlesEmptyNames() {
    #expect(MethodRenameRules.safeReplace(in: "[self doWork];", original: "doWork", replacement: "$1\\literal", filePath: "Example.h") == "[self $1\\literal];")
    #expect(MethodRenameRules.safeReplace(in: "unchanged", original: "", replacement: "X", filePath: "Example.m") == "unchanged")
}

@Test func renameRulesProtectsObjCPropertiesActionsOutletsAndCrossFileAccessorPairs() {
    let sources = [
        (text: """
        @property (nonatomic, strong) NSString * title;
        IBOutlet UILabel * caption;
        - (IBAction)handleTap:(id)sender;
        - (id)associatedThing;
        - (id)ordinaryMethod;
        """, filePath: "A.h"),
        (text: "- (void)setAssociatedThing:(id)value {}", filePath: "A.m")
    ]
    let names = MethodRenameRules.protectedMethods(in: sources)
    for name in ["title", "setTitle", "caption", "handleTap", "associatedThing", "setAssociatedThing"] {
        #expect(names.contains(name))
    }
    #expect(!names.contains("ordinaryMethod"))
}

@Test func renameRulesProtectsSwiftPropertiesAndInterfaceBindingsWithoutCommentProperties() {
    let text = """
    var storedValue: Int
    @IBOutlet weak var caption: UILabel!
    @IBAction func handleTap(_ sender: Any) {}
    // var commentedProperty: Int
    /* var blockCommentProperty: Int */
    func ordinaryMethod() {}
    """
    let names = MethodRenameRules.protectedMethods(in: [(text: text, filePath: "A.swift")])
    for name in ["storedValue", "caption", "handleTap"] {
        #expect(names.contains(name))
    }
    #expect(!names.contains("commentedProperty"))
    #expect(!names.contains("blockCommentProperty"))
    #expect(!names.contains("ordinaryMethod"))
}
