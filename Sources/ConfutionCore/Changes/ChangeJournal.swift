import Foundation

struct ChangeJournal: Codable {
    enum State: String, Codable { case pending, applied, restored }
    struct Entry: Codable {
        let relativePath: String
        let originalSHA256: String
        let appliedSHA256: String
        let backupName: String
        var state: State
    }
    var schemaVersion = 1
    let transactionID: UUID
    let root: URL
    var entries: [Entry]
}
