import Foundation

public enum GitIncrementalScope {
    /// Current working-tree bytes, not index blobs or a chosen commit baseline.
    public static func snapshot(_ snapshot: ProjectSnapshot, status: GitProjectStatus) throws -> ProjectSnapshot {
        guard snapshot.root.standardizedFileURL.resolvingSymlinksInPath() == status.projectRoot else { throw GitStatusError.malformed }
        let eligible = Set(status.entries.filter { !$0.isDeleted && !$0.isConflicted && $0.indexStatus != "!" }.map(\.path))
        return ProjectSnapshot(root: snapshot.root, files: snapshot.files.filter { eligible.contains($0.relativePath) }, skippedPaths: snapshot.skippedPaths)
    }
}
