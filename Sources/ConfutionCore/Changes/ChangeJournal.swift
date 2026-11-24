import Foundation

struct ChangeJournal: Codable {
    enum State: String, Codable { case pending, applied, restored }
    struct Entry: Codable {
        let relativePath: String
        let originalSHA256: String
        let appliedSHA256: String
        let backupName: String
        var candidateBackupName: String? = nil
        var state: State
    }
    struct RootIdentity: Codable, Equatable {
        let device: UInt64
        let inode: UInt64
    }
    var schemaVersion = 2
    let transactionID: UUID
    let root: URL
    var rootIdentity: RootIdentity? = nil
    var entries: [Entry]
}
