import Foundation
import Testing
@testable import ConfutionCore

private actor RenamingBackend: ModelBackend {
    private(set) var requests: [GenerationRequest] = []
    let output: String
    init(output: String) { self.output = output }
    func listModels() -> [ModelDescriptor] { [] }
    nonisolated func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let output = await self.record(request)
                continuation.yield(.text(output))
                continuation.yield(.finished)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    private func record(_ request: GenerationRequest) -> String { requests.append(request); return output }
}

struct DynamicSurfaceDetectionTests {
    @Test func swiftDetectionCoversMarkedDeclarationsSelectorsAndPublicSurfaces() {
        let source = #"""
        import UIKit
        @objc(CustomName) final class Bridge: NSObject {
            @objc dynamic var level = 0
            @IBAction func tapped(_ sender: Any) {}
            @IBOutlet weak var label: UILabel!
            override func viewDidLoad() { super.viewDidLoad() }
            @objc(doWork:with:) func work(_ a: Int, b: Int) {}
            func helper() {
                let s = #selector(tapped(_:)); _ = NSSelectorFromString("legacyCall:")
                _ = Selector("other"); _ = #keyPath(Bridge.level)
                let file = handle.open(); let raw = #"@objc func inRaw() {}"#
                let text = "@objc func inString() \(open)"
            }
            private func internalOnly() {}
        }
        public struct Api { public func call() {} func hidden() {} public private(set) var count = 0 }
        public enum Mode { case fast, slow(Int)
            case off }
        @objcMembers class Members: NSObject { var a = 1; func b() {}; class Inner { func notMember() {} } }
        @objc protocol Delegate { func didFinish(); @objc optional var progress: Double { get } }
        // @objc func commented() {}
        /* outer /* nested */ @objc func blockCommented() {} */
        """#
        let names = Set(RefactorProtection.detectedSurfaces(in: source, relativePath: "Sources/Bridge.swift"))
        for expected in ["CustomName", "Bridge", "level", "tapped", "label", "viewDidLoad", "doWork", "with", "work",
                         "legacyCall", "other", "Api", "call", "count", "Mode", "fast", "slow", "off",
                         "Members", "a", "b", "Inner", "Delegate", "didFinish", "progress"] {
            #expect(names.contains(expected), "missing \(expected)")
        }
        for excluded in ["internalOnly", "hidden", "helper", "notMember", "commented", "blockCommented",
                         "inString", "inRaw", "sender", "self", "super", "open", "file", "UILabel", "NSObject"] {
            #expect(!names.contains(excluded), "unexpected \(excluded)")
        }
    }

    @Test func objectiveCDetectionCoversSelectorsPropertiesAndTypes() {
        let source = """
        #import "A.h"
        @class Forward, Other;
        @interface Widget : NSObject <Delegate>
        @property (nonatomic, getter=isReady) BOOL ready;
        @property (nonatomic, copy) void (^completion)(int value);
        - (void)startWith:(int)count mode:(int)mode;
        + (instancetype)shared;
        @end
        @interface Widget (Extras)
        @end
        @implementation Widget
        @synthesize ready = _ready;
        - (void)startWith:(int)count mode:(int)mode {
            SEL s = @selector(finish:);
            Class c = NSClassFromString(@"Helper");
            Protocol *p = @protocol(Observer);
            int local = count + mode; // - (void)commented:(int)x;
            NSString *t = @"- (void)inString:(int)x";
        }
        @end
        """
        let names = Set(RefactorProtection.detectedSurfaces(in: source, relativePath: "Widget.m"))
        for expected in ["Forward", "Other", "Widget", "ready", "isReady", "completion", "startWith", "mode", "shared",
                         "Extras", "_ready", "finish", "Helper", "Observer"] {
            #expect(names.contains(expected), "missing \(expected)")
        }
        for excluded in ["local", "count", "commented", "inString", "value", "NSObject", "BOOL", "nonatomic", "s", "c", "t"] {
            #expect(!names.contains(excluded), "unexpected \(excluded)")
        }
        #expect(Set(RefactorProtection.detectedSurfaces(in: source, relativePath: "Widget.h")) == names)
    }

    @Test func unsupportedLanguagesDetectNothing() {
        #expect(RefactorProtection.detectedSurfaces(in: "class A { void b() {} }", relativePath: "lib/a.dart").isEmpty)
        #expect(RefactorProtection.detectedSurfaces(in: "@objc func a() {}", relativePath: "notes.txt").isEmpty)
    }

    @Test func detectionModeIsBoundToTemplateVersion() throws {
        let detecting = try RefactorProtection(symbols: [], detectsDynamicSurfaces: true)
        #expect(!detecting.isEmpty)
        #expect(detecting.templateVersion(base: "refactor-v1") == "refactor-v1+surfaces-v1")
        let both = try RefactorProtection.parse("keep", detectsDynamicSurfaces: true)
        let explicit = try RefactorProtection.parse("keep")
        #expect(both.templateVersion(base: "refactor-v1") == explicit.templateVersion(base: "refactor-v1") + "+surfaces-v1")
        #expect(both != explicit)
    }

    @Test func coordinatorRefusesCandidateDroppingDetectedName() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("A.swift", "final class A: NSObject { @objc func keepAlive() {} }\n")
        let snapshot = try await ProjectScanner().scan(root: directory.url, options: .init())
        let backend = RenamingBackend(output: "final class A: NSObject { @objc func renamed() {} }\n")
        let protection = try RefactorProtection(symbols: [], detectsDynamicSurfaces: true)
        let result = try await RefactorCoordinator().generate(snapshot: snapshot, paths: ["A.swift"], backend: backend,
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"), protection: protection)
        #expect(result.candidates.isEmpty)
        #expect(result.failures.map(\.kind) == [.protectedSymbolChanged])
        #expect(await backend.requests.first?.systemPrompt.hasSuffix("keep every occurrence spelled exactly): keepAlive") == true)
    }
}
