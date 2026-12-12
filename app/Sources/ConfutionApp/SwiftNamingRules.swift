import Foundation

/// Naming rules recovered from SwiftObfuscatorManager in the reference application.
enum SwiftNamingRules {
    struct Strategy: Identifiable, Sendable {
        let id: String
        let displayName: String
    }

    static let strategies = [
        Strategy(id: "ios_standard", displayName: "iOS标准风格"),
        Strategy(id: "ios_descriptive", displayName: "iOS描述风格"),
        Strategy(id: "professional", displayName: "专业技术风格"),
        Strategy(id: "mvvm_style", displayName: "MVVM架构风格"),
        Strategy(id: "creative", displayName: "创意风格"),
        Strategy(id: "mixed", displayName: "混合风格"),
        Strategy(id: "simple", displayName: "简洁风格")
    ]

    struct WordLists: Sendable {
        var iosSuffixes: [String]
        var businessDomains: [String]
        var nouns: [String]
        var verbs: [String]
        var adjectives: [String]
        var techTerms: [String]
        var animals: [String]
        var colors: [String]
    }

    static func generatedName(
        prefix: String = "",
        strategy: String = "mixed",
        wordLists: WordLists = .builtIn,
        randomIndex: @escaping (Int) -> Int = { Int.random(in: 0..<$0) },
        randomUnit: @escaping () -> Double = { Double.random(in: 0..<1) }
    ) -> String {
        let selected = strategies.first { $0.id == strategy || $0.displayName == strategy }?.id ?? "mixed"
        let generator = Generator(lists: wordLists, randomIndex: randomIndex, randomUnit: randomUnit)
        return prefix + (generator.name(for: selected) ?? generator.fallback())
    }

    private struct Generator {
        let lists: WordLists
        let randomIndex: (Int) -> Int
        let randomUnit: () -> Double

        func choose(_ words: [String]) -> String {
            words[randomIndex(words.count)]
        }

        // The original applies upper() to the first code point and lower() to the remainder.
        func pascal(_ word: String) -> String {
            guard let first = word.unicodeScalars.first else { return "" }
            return String(first).uppercased() + String(word.unicodeScalars.dropFirst()).lowercased()
        }

        func name(for strategy: String) -> String? {
            switch strategy {
            case "ios_standard":
                guard !lists.businessDomains.isEmpty, !lists.iosSuffixes.isEmpty else { return legacyCombination() }
                return pascal(choose(lists.businessDomains)) + choose(lists.iosSuffixes)
            case "ios_descriptive":
                guard !lists.businessDomains.isEmpty else { return name(for: "ios_standard") }
                if randomUnit() < 0.5, !lists.adjectives.isEmpty {
                    let base = pascal(choose(lists.adjectives)) + pascal(choose(lists.businessDomains))
                    if !lists.iosSuffixes.isEmpty, randomUnit() < 0.7 {
                        return base + choose(lists.iosSuffixes)
                    }
                    return base
                }
                return name(for: "ios_standard")
            case "professional":
                guard !lists.techTerms.isEmpty else { return name(for: "ios_standard") }
                let tech = pascal(choose(lists.techTerms))
                if randomUnit() < 0.5, !lists.nouns.isEmpty {
                    return tech + pascal(choose(lists.nouns))
                }
                return tech + (lists.iosSuffixes.isEmpty ? "Handler" : choose(lists.iosSuffixes))
            case "mvvm_style":
                guard !lists.businessDomains.isEmpty else { return name(for: "ios_standard") }
                return pascal(choose(lists.businessDomains)) + choose(Self.mvvmSuffixes)
            case "creative":
                let pool = lists.animals + lists.colors
                guard !pool.isEmpty else { return name(for: "ios_standard") }
                return pascal(choose(pool)) + (lists.iosSuffixes.isEmpty ? "Handler" : choose(lists.iosSuffixes))
            case "simple":
                let tech = lists.techTerms.isEmpty ? "Data" : pascal(choose(lists.techTerms))
                return tech + choose(Self.simpleSuffixes)
            default:
                let ticket = randomIndex(100) + 1
                var cumulative = 0
                for (pattern, weight) in Self.mixedPatterns {
                    cumulative += weight
                    if ticket <= cumulative {
                        // The reference calls this bound method without its required
                        // strategy_config argument. Its caught TypeError takes the
                        // outer random fallback; direct MVVM generation works normally.
                        return pattern == "mvvm_style" ? nil : name(for: pattern)
                    }
                }
                return nil
            }
        }

        func legacyCombination() -> String? {
            var available = [lists.nouns, lists.adjectives].filter { !$0.isEmpty }
            guard !available.isEmpty else { return nil }
            let count = min(randomIndex(2) + 2, available.count)
            var words: [String] = []
            for _ in 0..<count {
                let selectedList = available.remove(at: randomIndex(available.count))
                words.append(pascal(choose(selectedList)))
            }
            return words.joined()
        }

        func fallback() -> String {
            let uppercase = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init)
            let letters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init)
            return choose(uppercase) + (0..<8).map { _ in choose(letters) }.joined()
        }

        static let mvvmSuffixes = ["ViewModel", "View", "Model", "UseCase", "Repository", "Coordinator"]
        static let simpleSuffixes = ["Helper", "Loader", "Saver", "Maker", "Builder", "Handler", "Fetcher", "Sender", "Parser", "Writer", "Reader", "Cleaner"]
        static let mixedPatterns = [("ios_standard", 35), ("mvvm_style", 25), ("ios_descriptive", 15),
                                    ("professional", 15), ("simple", 7), ("creative", 3)]
    }
}

extension SwiftNamingRules.WordLists {
    // Exact built-in lists; repeated entries retain the original selection weights.
    static let builtIn = Self(
        iosSuffixes: [
            "Controller", "ViewController", "View", "Cell", "TableViewCell", "CollectionViewCell", "Manager", "Service",
            "Handler", "Coordinator", "Router", "Navigator", "Presenter", "Interactor", "UseCase", "Repository",
            "DataSource", "Delegate", "Provider", "Factory", "Builder", "Configurator", "Assembler", "Module",
            "Worker", "Helper", "Utility", "Extension", "Protocol", "Model", "ViewModel", "Store",
            "State", "Reducer", "Action", "Middleware", "Adapter", "Transformer", "Mapper", "Converter",
            "Parser", "Serializer", "Validator", "Formatter", "Calculator", "Animator", "Transition", "Layout",
            "Constraint", "Style", "Theme", "Appearance", "Configuration", "Observer", "Publisher", "Subscriber",
            "Listener", "Notifier", "Dispatcher", "Cache", "Storage", "Database", "Persistence", "Repository",
            "Gateway", "Client", "Server", "Connection", "Session", "Request", "Response", "Task",
            "Operation", "Queue", "Scheduler", "Timer", "Monitor", "Logger", "Tracker", "Analytics",
            "Reporter", "Debugger", "Profiler"
        ],
        businessDomains: [
            "User", "Account", "Profile", "Auth", "Login", "Register", "Password", "Home",
            "Feed", "Timeline", "Stream", "Content", "Media", "Image", "Video", "Audio",
            "Message", "Chat", "Notification", "Push", "Alert", "Banner", "Toast", "Payment",
            "Order", "Cart", "Checkout", "Product", "Catalog", "Inventory", "Search", "Filter",
            "Sort", "List", "Grid", "Detail", "Preview", "Settings", "Preference", "Option",
            "Config", "Feature", "Permission", "Network", "API", "Endpoint", "Resource", "Data",
            "Cache", "Sync", "Location", "Map", "Route", "Navigation", "Direction", "Place",
            "Social", "Share", "Like", "Comment", "Follow", "Friend", "Contact", "Document",
            "File", "Folder", "Upload", "Download", "Export", "Import", "Calendar", "Event",
            "Schedule", "Reminder", "Task", "Todo", "Note", "Wallet", "Transaction", "Balance",
            "Currency", "Exchange", "Transfer", "Report", "Chart", "Graph", "Statistic", "Metric",
            "Dashboard", "Summary", "Theme", "Style", "Font", "Color", "Icon", "Asset",
            "Resource", "Camera", "Photo", "Gallery", "Album", "Scan", "Capture", "Record",
            "Player", "Playback", "Stream", "Buffer", "Codec", "Format", "Quality"
        ],
        nouns: [
            "manager", "controller", "service", "handler", "processor", "builder", "factory", "validator",
            "parser", "formatter", "converter", "transformer", "repository", "gateway", "client", "server",
            "engine", "driver", "adapter", "wrapper", "monitor", "tracker", "analyzer", "calculator",
            "generator", "provider", "helper", "utility", "container", "registry", "cache", "storage",
            "database", "coordinator", "navigator", "router", "presenter", "interactor", "usecase", "dispatcher",
            "publisher", "subscriber", "observer", "listener", "notifier", "loader", "fetcher", "sender",
            "receiver", "encoder", "decoder", "serializer", "authenticator", "authorizer", "verifier", "inspector",
            "scanner", "detector", "composer", "renderer", "painter", "drawer", "animator", "transitioner",
            "scheduler", "executor", "runner", "worker", "operator", "performer", "mediator", "proxy",
            "decorator", "facade", "bridge", "strategy", "template", "iterator", "visitor", "memento",
            "prototype", "singleton", "flyweight"
        ],
        verbs: [
            "create", "build", "make", "generate", "produce", "construct", "assemble", "process",
            "handle", "manage", "control", "execute", "perform", "run", "update", "modify",
            "change", "transform", "convert", "parse", "format", "validate", "verify", "check",
            "test", "monitor", "track", "analyze", "calculate", "compute", "evaluate", "resolve",
            "configure", "initialize", "load", "fetch", "send", "receive", "encode", "decode",
            "serialize", "authenticate", "authorize", "refresh", "sync", "cache", "store", "persist",
            "compose", "render", "draw", "animate", "transition", "present", "display", "schedule",
            "dispatch", "publish", "subscribe", "observe", "notify", "emit", "search", "filter",
            "sort", "group", "merge", "split", "join", "combine", "register", "unregister",
            "bind", "unbind", "attach", "detach", "connect", "start", "stop", "pause",
            "resume", "reset", "clear", "flush", "purge"
        ],
        adjectives: [
            "smart", "quick", "fast", "rapid", "swift", "dynamic", "flexible", "robust",
            "secure", "safe", "reliable", "stable", "efficient", "optimal", "advanced", "modern",
            "latest", "enhanced", "improved", "extended", "custom", "generic", "specific", "global",
            "local", "remote", "virtual", "abstract", "concrete", "complex", "simple", "basic",
            "standard", "primary", "secondary", "default", "main", "core", "base", "root",
            "internal", "external", "private", "public", "shared", "common", "unified", "native",
            "hybrid", "legacy", "deprecated", "experimental", "beta", "stable", "persistent", "transient",
            "cached", "lazy", "eager", "async", "sync", "reactive", "observable", "bindable",
            "injectable", "configurable", "extensible"
        ],
        techTerms: [
            "data", "info", "meta", "config", "setup", "init", "core", "base",
            "framework", "library", "module", "component", "element", "item", "object", "entity",
            "model", "view", "context", "session", "state", "event", "action", "task",
            "job", "queue", "stack", "tree", "graph", "node", "edge", "link",
            "connection", "network", "protocol", "token", "credential", "permission", "scope", "role",
            "policy", "schema", "migration", "transaction", "query", "cursor", "index", "endpoint",
            "resource", "payload", "header", "body", "param", "stream", "buffer", "chunk",
            "batch", "page", "offset", "limit", "snapshot", "diff", "patch", "delta",
            "version", "revision", "hash", "pool", "channel", "socket", "pipe", "bus",
            "hub", "bridge", "chain", "pipeline", "workflow", "flow", "process", "routine"
        ],
        animals: [
            "tiger", "lion", "eagle", "falcon", "hawk", "wolf", "fox", "bear",
            "shark", "whale", "dolphin", "panther", "leopard", "cheetah", "jaguar", "python",
            "cobra", "viper", "dragon", "phoenix", "griffin", "pegasus", "unicorn", "rhino",
            "elephant", "buffalo", "stallion", "mustang", "raven", "owl", "condor", "crane",
            "swan", "heron", "pelican", "lynx", "cougar", "puma", "ocelot", "bobcat",
            "caracal", "serval"
        ],
        colors: [
            "red", "blue", "green", "yellow", "orange", "purple", "pink", "brown",
            "black", "white", "gray", "silver", "gold", "bronze", "copper", "crimson",
            "azure", "emerald", "amber", "violet", "indigo", "magenta", "cyan", "lime",
            "olive", "navy", "maroon", "teal", "aqua", "coral", "scarlet", "ruby",
            "sapphire", "jade", "pearl", "ivory", "onyx", "obsidian"
        ]
    )
}
