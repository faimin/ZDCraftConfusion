import CryptoKit
import Foundation

/// Reimplemented policy from PromptGenerator @0x100ec9018 and
/// FlutterPromptGenerator @0x100ea65c4. Wording is original to this rebuild.
enum RefactorRules {
    enum Delivery: Sendable { case apiResponse, agentResponse, agentFileEdit }
    static let directions = ["结构重组型", "控制流变换型", "数据流重构型", "表达式变换型", "设计模式注入型"]
    static let techniques = [
        "拆出辅助类、私有协议、门面和构建器；按职责分散到私有扩展中。",
        "用映射分派、状态机、责任链、递归或反向迭代重组执行路径。",
        "用中间数据容器、处理管道和上下文对象重组数据传递与赋值。",
        "互换三元与分支表达式，提取布尔判断，替换字符串及集合构造和等价算术。",
        "按需要组合观察者、命令、模板方法、代理和组合模式，拆开原调用链。"
    ]
    struct NamingDomain: Sendable {
        let theme: String
        let nouns: String
        let verbs: String
    }
    static let domains: [NamingDomain] = [
        .init(theme: "航海与导航", nouns: "Beacon Compass Helm Anchor Voyage Meridian Harbor Rudder Stern Bow", verbs: "Navigate Chart Steer Dock Traverse Moor Sail Pilot"),
        .init(theme: "天文与宇宙", nouns: "Nebula Quasar Orbit Pulsar Zenith Eclipse Corona Asteroid Parallax Apogee", verbs: "Observe Calibrate Align Radiate Gravitate Oscillate Converge Refract"),
        .init(theme: "冶金与锻造", nouns: "Anvil Crucible Ingot Alloy Forge Temper Slag Smelter Quench Bellows", verbs: "Forge Smelt Anneal Harden Weld Refine Mold Cast"),
        .init(theme: "水利与流体", nouns: "Conduit Valve Reservoir Turbine Sluice Aqueduct Basin Weir Flume Spillway", verbs: "Channel Regulate Divert Siphon Irrigate Drain Cascade Pressurize"),
        .init(theme: "电子与信号", nouns: "Circuit Transistor Capacitor Inductor Relay Oscillator Amplifier Diode Resistor Modulator", verbs: "Modulate Amplify Rectify Filter Attenuate Multiplex Decode Transduce"),
        .init(theme: "地质与矿物", nouns: "Stratum Mantle Tectonic Basalt Geode Quartzite Moraine Caldera Schist Obsidian", verbs: "Excavate Erode Deposit Crystallize Fracture Compact Stratify Metamorphose"),
        .init(theme: "纺织与编织", nouns: "Loom Spindle Warp Weft Bobbin Shuttle Fiber Skein Spool Selvage", verbs: "Weave Spin Braid Knit Felt Dye Spool Card"),
        .init(theme: "光学与折射", nouns: "Prism Lens Aperture Spectrum Photon Focal Grating Mirror Collimator Chromatic", verbs: "Refract Diffract Polarize Collimate Focus Scatter Reflect Disperse")
    ]

    // Python int(full hexdigest, 16) % count, without truncating to a machine word.
    static func directionIndex(path: String) -> Int {
        Insecure.MD5.hash(data: Data(path.utf8)).reduce(0) { ($0 * 256 + Int($1)) % directions.count }
    }
    static func domainIndex(path: String) -> Int {
        Insecure.SHA1.hash(data: Data(path.utf8)).reduce(0) { ($0 * 256 + Int($1)) % domains.count }
    }

    static let nativePolicy = """
    先在内部分析文件角色、私有定义和外部依赖，再规划拆分，最后仅输出完整代码。
    保护系统及第三方API、头文件接口、Swift public/open、getter/setter、动态反射
    NSClassFromString/NSSelectorFromString/@objc、宏与枚举值、协议必需方法、模型字段与序列化映射。
    仅改变本文件的私有实现、私有类型、闭包、内部控制流和数据传递。
    私有方法超过8行必须拆成2~4个单一职责方法；超过20行必须拆成4~8个原子方法。
    分支体、循环体、顺序步骤、参数构造、校验、回调、复杂条件和连续赋值分别提取。
    方法数量至少翻倍，每个方法不超过10行有效代码，同时改变类型组织、控制流、数据传递与所有私有命名。
    新私有类型采用动词+名词+后缀，方法采用_动词名词，变量采用有意义的复合词；不用原名或近义变体。
    合并可静态合并的字符串；纯打印语句用 #if DEBUG 包裹。
    Swift可使用guard/if、集合操作/循环、显式/尾随闭包、可选switch、属性观察/私有setter、lazy/延迟初始化的等价形式。
    Objective-C可调整遍历方式、等价调度、点语法/访问器、集合构造和字符串构造，保持线程、生命周期和输出语义。
    不改变可观察行为，不改外部类型，不添加注释、依赖或会被优化掉的无效代码，不保留原有函数粒度和调用结构。
    """
    static let dartPolicy = """
    对Flutter/Dart做结构重构，保持完整可编译文件。保护无下划线前缀的公开API、build/initState/dispose/setState等生命周期、
    toJson/fromJson/toMap/copyWith等序列化、@override方法、数据模型字段/@JsonKey、import/export/part声明。
    重构下划线前缀的私有方法、私有类/mixin/extension及闭包内部；运用单一职责、依赖倒置、开闭原则、最少耦合和组合。
    可提取辅助类、私有扩展/mixin、工厂、构建器，重组方法/参数/责任链/状态机、表驱动、早返回、管道、递归/迭代和私有值对象。
    新私有类型取主类2~3个特征字母作唯一前缀并结合功能命名；数据模型字段与序列化方法不动，可加私有辅助实现。
    保持Widget的build签名和返回类型，只重组内部私有构建逻辑。不得新增外部依赖、注释、解释或无实际逻辑的冗余代码。
    """

    static func policy(path: String, symbols: Set<String>) -> String {
        let isDart = path.hasSuffix(".dart")
        let direction = directionIndex(path: path)
        let domain = domains[domainIndex(path: path)]
        let language = isDart ? dartPolicy : nativePolicy + "\n指定方向：\(directions[direction])。\(techniques[direction])\n命名领域：\(domain.theme)；名词：\(domain.nouns)；动词：\(domain.verbs)。"
        return """
        \(language)
        本文件受保护符号：\(symbols.sorted().joined(separator: ", "))
        «U数字»和«S数字»为敏感数据锚点，必须逐字保留，不删除、不拆分、不转义。
        """
    }

    static func prompt(file: SourceFileRef, code: String, protection: SymbolProtection, fragmentContext: String? = nil,
                       delivery: Delivery = .apiResponse) -> String {
        let symbols = protection.symbols(in: code)
        let language = file.absolutePath.hasSuffix(".dart") ? "dart" : (file.absolutePath.hasSuffix(".swift") ? "swift" : "objective-c")
        var output: String
        if let fragmentContext {
            output = "本次处理的是声明片段，外围上下文：\(fragmentContext)。仅返回该片段的完整替换代码，可增加片段内辅助方法；不要添加import、外围类型或解释。不要更改片段外调用依赖的已有声明名称和签名。"
        } else { output = "只返回一个\(language)代码围栏中的完整文件。" }
        var rules = policy(path: file.absolutePath, symbols: symbols)
        if delivery == .agentResponse {
            output += "\n交付方式：仅在最终回复中返回一个\(language)代码围栏，包含本次输入的完整替换源码。输入已完整提供，无需读取文件。不要调用工具、不要编辑文件、不要使用apply_patch，也不要输出补丁或完成说明。应用负责校验并生成候选文件。"
        } else if delivery == .agentFileEdit {
            rules = rules.replacingOccurrences(of: "最后仅输出完整代码", with: "最后保存完整代码")
            output = "交付方式：只编辑临时工作区的 \(file.relativePath)，一次写回完整替换源码，不生成其他文件；最终回复只简要报告完成或失败。"
            if let fragmentContext {
                output += "\n输入是声明片段，外围上下文：\(fragmentContext)。仅替换该片段，不添加import或外围类型，不更改片段外调用依赖的已有声明名称和签名。"
            }
        }
        return "\(rules)\n\(output)\n文件：\(file.relativePath)\n```\(language)\n\(code)\n```"
    }

    static func agentPrompt(files: [SourceFileRef], protection: SymbolProtection) -> String {
        let plans = files.map { file in
            let code = (try? String(contentsOfFile: file.absolutePath, encoding: .utf8)) ?? ""
            let symbols = protection.symbols(in: code).sorted().joined(separator: ", ")
            if file.absolutePath.hasSuffix(".dart") { return "\(file.relativePath)：使用Dart规则；保护：\(symbols)" }
            let domain = domains[domainIndex(path: file.absolutePath)]
            return "\(file.relativePath)：\(directions[directionIndex(path: file.absolutePath)])；\(domain.theme)；名词\(domain.nouns)；动词\(domain.verbs)；保护：\(symbols)"
        }.joined(separator: "\n")
        return """
        按以下规则直接重构列出的文件，仅修改列表中的文件。先去除注释但保留字符串内容，保护URL及格式/插值参数，完成后逐一检查语法与公开接口，报告失败文件。
        \(files.contains(where: { !$0.absolutePath.hasSuffix(".dart") }) ? nativePolicy : "")
        \(files.contains(where: { $0.absolutePath.hasSuffix(".dart") }) ? dartPolicy : "")
        \(plans)
        """
    }
}

/// Header/public-interface collection mirrors the original collection scope.
/// The lexical extraction is this implementation; parser edge cases are tracked separately.
struct SymbolProtection: Sendable {
    var identifiers: Set<String> = []

    func symbols(in code: String) -> Set<String> {
        identifiers.filter { name in
            let pattern = "(?<![A-Za-z0-9_])" + NSRegularExpression.escapedPattern(for: name) + "(?![A-Za-z0-9_])"
            return code.range(of: pattern, options: .regularExpression) != nil
        }
    }

    static func collect(root: String, unprotectedDirectories: [String]) -> SymbolProtection {
        var result = SymbolProtection()
        guard !root.isEmpty, let walker = FileManager.default.enumerator(atPath: root) else { return result }
        let excluded = unprotectedDirectories.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        for case let relative as String in walker {
            let parts = relative.split(separator: "/").map(String.init)
            // These are protection-collection exclusions, not source-scan exclusions.
            if parts.contains(where: { [".git", "build", "DerivedData", ".build", ".dart_tool", ".confution-backups"].contains($0) }) { walker.skipDescendants(); continue }
            let file = URL(fileURLWithPath: root).appendingPathComponent(relative)
            if excluded.contains(where: { file.path == $0 || file.path.hasPrefix($0 + "/") }) { continue }
            let thirdParty = parts.contains { ["Pods", "Carthage"].contains($0) || $0.hasSuffix(".framework") || $0.hasSuffix(".xcframework") }
            if thirdParty && file.pathExtension != "h" { continue }
            guard ["h", "swift", "dart"].contains(file.pathExtension),
                  let code = try? String(contentsOf: file, encoding: .utf8) else { continue }
            result.identifiers.formUnion(declarations(code: code, extension: file.pathExtension))
        }
        return result
    }

    static func declarations(code: String, extension ext: String) -> Set<String> {
        var names = Set<String>()
        func collect(_ pattern: String, group: Int = 1) {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
            for match in regex.matches(in: code, range: NSRange(code.startIndex..., in: code)) {
                if let range = Range(match.range(at: group), in: code) { names.insert(String(code[range])) }
            }
        }
        if ext == "h" {
            collect(#"[-+]\s*\([^)]+\)\s*(\w+)"#)
            collect(#"\b(\w+)\s*:\s*\([^)]+\)"#)
            collect(#"@property\b[^;]*?\b(\w+)\s*;"#)
            // Explicit getter/setter names are part of the interface as well.
            collect(#"\b(?:getter|setter)\s*=\s*(\w+)"#)
            let propertyRegex = try? NSRegularExpression(pattern: #"@property\b[^;]*?\b(\w+)\s*;"#)
            for m in propertyRegex?.matches(in: code, range: NSRange(code.startIndex..., in: code)) ?? [] {
                guard let range = Range(m.range(at: 1), in: code) else { continue }
                let name = String(code[range])
                names.insert("set" + name.prefix(1).uppercased() + name.dropFirst())
                if !name.hasPrefix("is") { names.insert("is" + name.prefix(1).uppercased() + name.dropFirst()) }
                else if name.count > 2 {
                    let base = String(name.dropFirst(2))
                    names.insert(base.prefix(1).lowercased() + base.dropFirst())
                    names.insert("set" + base)
                }
            }
        } else if ext == "swift" {
            collect(#"\b(?:public|open)\s+(?:(?:static|class|final|override|nonisolated|mutating)\s+)*(?:func|var|let|class|struct|enum|protocol|typealias)\s+(\w+)"#)
            collect(#"@objc(?:\([^)]*\))?\s+(?:(?:private|fileprivate|internal|public|open|final|dynamic|override|static|class)\s+)*(?:func|var|let|class)\s+(\w+)"#)
            names.formUnion(inheritedSwiftExposure(code))
        } else {
            collect(#"\b(?:class|mixin|enum|extension)\s+([A-Za-z]\w*)"#)
            collect(#"(?m)^\s*(?:[A-Za-z_<>,?]+\s+)+([A-Za-z]\w*)\s*(?:\(|[;=])"#)
        }
        return names
    }

    /// Conservative protection extension: inherited public/ObjC scope must
    /// not disappear just because each member omits an explicit modifier.
    private static func inheritedSwiftExposure(_ code: String) -> Set<String> {
        let masked = SourceChunker.maskLiteralsAndComments(code)
        let source = masked as NSString
        let units = Array(masked.utf16)
        let scopes = try! NSRegularExpression(pattern: #"(?:\b(?:public|open)\s+extension|@objcMembers\s+(?:(?:public|open|internal|final|nonisolated)\s+)*class)\s+(\w+)[^{]*\{"#)
        let members = try! NSRegularExpression(pattern: #"(?<![\w@])(?:(?:@\w+(?:\([^)]*\))?|private|fileprivate|internal|public|open|final|dynamic|override|static|class|nonisolated|mutating|lazy|weak|unowned)\s+)*(?:func|var|let|class|struct|enum|typealias)\s+(\w+)"#)
        var names = Set<String>()
        for scope in scopes.matches(in: masked, range: NSRange(location: 0, length: source.length)) {
            names.insert(source.substring(with: scope.range(at: 1)))
            let start = NSMaxRange(scope.range)
            var end = start, depth = 1
            while end < units.count && depth > 0 {
                if units[end] == 123 { depth += 1 }
                if units[end] == 125 { depth -= 1 }
                end += 1
            }
            guard depth == 0 else { continue }
            var cursor = start, memberDepth = 1
            for member in members.matches(in: masked, range: NSRange(location: start, length: end - start - 1)) {
                while cursor < member.range.location {
                    if units[cursor] == 123 { memberDepth += 1 }
                    if units[cursor] == 125 { memberDepth -= 1 }
                    cursor += 1
                }
                let declaration = source.substring(with: member.range)
                guard memberDepth == 1,
                      declaration.range(of: #"\b(?:private|fileprivate)\b|@nonobjc\b"#, options: .regularExpression) == nil else { continue }
                names.insert(source.substring(with: member.range(at: 1)))
            }
        }
        return names
    }
}
