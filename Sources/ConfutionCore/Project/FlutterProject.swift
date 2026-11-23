import Foundation

public enum FlutterProjectError: Error, Sendable {
    case invalidManifest, unsupportedManifest
}

public struct FlutterProject: Sendable {
    public let packageName: String
    public let manifestSHA256: String
    public let snapshot: ProjectSnapshot

    public static func inspect(snapshot: ProjectSnapshot) throws -> FlutterProject {
        let manifest = try manifestData(root: snapshot.root)
        let name = try packageName(in: manifest)
        let files = snapshot.files.filter { file in
            let path = file.relativePath
            let parts = path.split(separator: "/")
            guard parts.count >= 2, ["lib", "test", "integration_test"].contains(parts[0]),
                  path.hasSuffix(".dart"), !path.hasSuffix(".g.dart"), !path.hasSuffix(".freezed.dart"),
                  !parts.contains(where: { ["generated", ".dart_tool", "build"].contains($0) }) else { return false }
            return true
        }
        return FlutterProject(packageName: name, manifestSHA256: FileDigest.sha256(manifest),
            snapshot: .init(root: snapshot.root, files: files, skippedPaths: snapshot.skippedPaths))
    }

    public func manifestIsCurrent() throws -> Bool {
        FileDigest.sha256(try Self.manifestData(root: snapshot.root)) == manifestSHA256
    }

    private static func manifestData(root: URL) throws -> Data {
        let url = try ChangeValidator.file(root: root, relativePath: "pubspec.yaml")
        return try StegoResourceLoader.readRegularFile(from: url, maxBytes: 65_536)
    }

    /// Recognizes a deliberately restricted block-YAML profile, not general YAML.
    /// Unsupported syntax is refused rather than guessed or executed.
    public static func packageName(in data: Data) throws -> String {
        guard data.count <= 65_536, let text = String(data: data, encoding: .utf8), !text.contains("\0") else { throw FlutterProjectError.invalidManifest }
        var topKeys: Set<String> = []
        var section = "", child = ""
        var name: String?
        var flutterSDK = false
        var dependencyKeys: Set<String> = []
        var sdkSeen = false
        var blockIndents: [Int] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.components(separatedBy: " #")[0]
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard !line.contains("\t"), !trimmed.contains("&"), !trimmed.contains("*"),
                  !trimmed.contains("!"), !trimmed.contains("{"), !trimmed.contains("}"),
                  !trimmed.contains("["), !trimmed.contains("]"),
                  !trimmed.hasPrefix("---"), !trimmed.hasPrefix("...") else { throw FlutterProjectError.unsupportedManifest }
            let indent = line.prefix(while: { $0 == " " }).count
            guard indent % 2 == 0 else { throw FlutterProjectError.unsupportedManifest }
            while let last = blockIndents.last, last >= indent { blockIndents.removeLast() }
            if indent > 0 {
                guard let parent = blockIndents.last, indent == parent + 2 else { throw FlutterProjectError.unsupportedManifest }
            }
            guard let structuralColon = trimmed.firstIndex(of: ":"), !trimmed.hasPrefix("-") else { throw FlutterProjectError.unsupportedManifest }
            let structuralValue = trimmed[trimmed.index(after: structuralColon)...].trimmingCharacters(in: .whitespaces)
            guard !["|", ">"].contains(structuralValue) else { throw FlutterProjectError.unsupportedManifest }
            if structuralValue.isEmpty { blockIndents.append(indent) }
            if indent == 0 {
                guard let colon = trimmed.firstIndex(of: ":") else { throw FlutterProjectError.invalidManifest }
                let key = String(trimmed[..<colon])
                guard !key.isEmpty, key.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "_") }), topKeys.insert(key).inserted else { throw FlutterProjectError.invalidManifest }
                section = key; child = ""
                let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if key == "name" {
                    guard !value.isEmpty, value.first!.isASCII, value.first!.isLowercase,
                          value.allSatisfy({ $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "_") }) else { throw FlutterProjectError.invalidManifest }
                    name = value
                }
                if key == "dependencies", !value.isEmpty { throw FlutterProjectError.unsupportedManifest }
            } else if section == "dependencies" {
                guard let colon = trimmed.firstIndex(of: ":") else { throw FlutterProjectError.unsupportedManifest }
                let key = String(trimmed[..<colon])
                let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if indent == 2 {
                    guard !key.isEmpty, key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { throw FlutterProjectError.unsupportedManifest }
                    guard dependencyKeys.insert(key).inserted else { throw FlutterProjectError.invalidManifest }
                    child = key
                    if key == "flutter", !value.isEmpty { throw FlutterProjectError.unsupportedManifest }
                } else if child == "flutter" {
                    guard indent == 4, key == "sdk", !sdkSeen, value == "flutter" else { throw FlutterProjectError.unsupportedManifest }
                    sdkSeen = true; flutterSDK = true
                } else { throw FlutterProjectError.unsupportedManifest }
            }
        }
        guard let name, flutterSDK else { throw FlutterProjectError.invalidManifest }
        return name
    }
}
