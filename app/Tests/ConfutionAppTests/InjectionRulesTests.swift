import Foundation
import Testing
@testable import ConfutionApp

private func compileInjectionFixture(_ methods: String) async throws -> (status: Int32, stdout: String, stderr: String) {
    let source = """
    __attribute__((objc_root_class)) @interface InjectionFixture @end
    @implementation InjectionFixture
    \(methods)
    @end
    """
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("injection-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let input = directory.appendingPathComponent("Fixture.mm")
    try source.write(to: input, atomically: true, encoding: .utf8)
    return await ProcessRunner.run(
        executable: "/usr/bin/clang",
        arguments: ["-fsyntax-only", "-std=c++17", input.path], timeoutSeconds: 15)
}

@Test(arguments: ["方法开始", "方法中间", "方法结束", "随机位置", "多个位置"])
func injectionRulesPreserveLiteralsAndCompile(position: String) async throws {
    let literal = #""a long literal with braces { } and escaped \" quotes that must remain untouched""#
    let methods = """
    - (int)first {
        const char *text = \(literal);
        int sum = 0;
        for (int i = 0; i < 3; i++) { sum += i; }
        if (sum > 1) { sum++; } else { sum--; }
        return sum + (text[0] != 0);
    }
    - (int)second { return 2; }
    """
    var settings = CodeInjector.Settings()
    settings.ratio = 100
    settings.randomized = false
    settings.position = position
    let result = InjectionRules.inject(into: methods, settings: settings, seed: 42)
    #expect(result.1 == 2)
    #expect(result.2 == 2)
    #expect(result.0.contains(literal))
    let compilation = try await compileInjectionFixture(result.0)
    #expect(compilation.status == 0, "\(position): \(compilation.stderr)")
}

@Test(arguments: [4, 5])
func injectionRulesFlattenedSnippetsCompile(complexity: Int) async throws {
    var settings = CodeInjector.Settings()
    settings.complexity = complexity
    settings.flatten = true
    let snippet = InjectionRules.snippet(settings: settings, methodIndex: 1, seed: 42)
    let compilation = try await compileInjectionFixture("- (void)work {\n\(snippet)\n}")
    #expect(compilation.status == 0, "Complexity \(complexity): \(compilation.stderr)")
}

@Test func injectionRulesIgnoreCommentedMethodHeaders() async throws {
    let methods = """
    /*
    - (void)fake { this is commented out; }
    */
    - (void)real { (void)0; }
    """
    var settings = CodeInjector.Settings()
    settings.ratio = 100
    settings.randomized = false
    let result = InjectionRules.inject(into: methods, settings: settings, seed: 42)
    #expect(result.1 == 1)
    #expect(result.2 == 1)
    #expect(result.0.contains("- (void)fake { this is commented out; }"))
    let compilation = try await compileInjectionFixture(result.0)
    #expect(compilation.status == 0, "\(compilation.stderr)")
}

@Test(arguments: ["方法中间", "方法结束", "随机位置", "多个位置"])
func injectionRulesKeepCompoundStatementsIntact(position: String) async throws {
    let raw = #"R"tag(raw " quote } ; and { braces)tag""#
    let methods = """
    - (int)work {
        const char *text = \(raw);
        int value = 0;
        if (text[0]) value++; else value--;
        do value++; while (value < 3);
        return value;
    }
    """
    var settings = CodeInjector.Settings()
    settings.ratio = 100
    settings.randomized = false
    settings.position = position
    let result = InjectionRules.inject(into: methods, settings: settings, seed: 42)
    #expect(result.1 == 1)
    #expect(result.0.contains(raw))
    let compilation = try await compileInjectionFixture(result.0)
    #expect(compilation.status == 0, "\(position): \(compilation.stderr)")
}

@Test func injectionRulesSkipConditionalCompilationBodies() {
    let methods = """
    - (int)work {
    #if CHOICE
        return 1;
    #else
        return 2;
    #endif
    }
    """
    var settings = CodeInjector.Settings()
    settings.ratio = 100
    let result = InjectionRules.inject(into: methods, settings: settings, seed: 42)
    #expect(result.0 == methods)
    #expect(result.1 == 0)
    #expect(result.2 == 1)
}

@Test func injectionRulesTrimFiltersAndIgnoreConfigComments() {
    let methods = "- (void)skip { (void)0; }\n- (void)keep { (void)0; }"
    var settings = CodeInjector.Settings()
    settings.ratio = 100
    settings.randomized = false
    settings.filterPatterns = ["", "# comments are configuration notes", " ^skip$ "]
    let result = InjectionRules.inject(into: methods, settings: settings, seed: 42)
    #expect(result.1 == 1)
    #expect(result.2 == 2)
    #expect(result.0.hasPrefix("- (void)skip { (void)0; }"))
}
