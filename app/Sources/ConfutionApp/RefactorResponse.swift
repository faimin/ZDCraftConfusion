import Foundation

enum RefactorResponse {
    static func code(from response: String, isDart: Bool, returnsSource: Bool, original: String) -> String? {
        // Edited files are already source: do not interpret their string
        // literals or comments as API prose or markdown fences.
        if returnsSource { return response }
        if isDart { return extractDart(response) }
        return response.contains("保持") || response.contains("保留")
            ? original : AppState.stripCodeFences(response)
    }

    /// Flutter manager _extract_dart_code @0x100b783e0.
    static func extractDart(_ response: String) -> String? {
        for pattern in [#"```dart\s*([\s\S]*?)```"#, #"```\s*([\s\S]*?)```"#] {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
               let match = regex.firstMatch(in: response, range: NSRange(response.startIndex..., in: response)),
               let range = Range(match.range(at: 1), in: response) {
                return String(response[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        let code = response.trimmingCharacters(in: .whitespacesAndNewlines)
        return code.hasPrefix("import ") || code.hasPrefix("class ") ? code : nil
    }
}
