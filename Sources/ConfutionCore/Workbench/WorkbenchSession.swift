import Foundation
import Observation

@MainActor @Observable public final class WorkbenchSession {
    public private(set) var snapshot: ProjectSnapshot?
    public private(set) var isScanning = false
    public private(set) var errorMessage: String?
    private let scanner: any ProjectScanning
    private var generationID = UUID()
    private var operation: Task<ProjectSnapshot, any Error>?

    public init(scanner: any ProjectScanning = ProjectScanner()) {
        self.scanner = scanner
    }

    @discardableResult public func scan(root: URL, options: ScanOptions = .init()) async -> JobStatus {
        cancel()
        let id = UUID()
        generationID = id
        snapshot = nil
        errorMessage = nil
        isScanning = true
        let scanner = scanner
        let operation = Task {
            try ScanSettings(options: options).validate()
            return try await scanner.scan(root: root, options: options)
        }
        self.operation = operation
        do {
            let result = try await operation.value
            guard generationID == id else { return .cancelled }
            snapshot = result
        } catch {
            guard generationID == id else { return .cancelled }
            if !(error is CancellationError) { errorMessage = error.localizedDescription }
        }
        guard generationID == id else { return .cancelled }
        isScanning = false
        self.operation = nil
        return errorMessage != nil ? .failed : (snapshot == nil ? .cancelled : .succeeded)
    }

    public func cancel() {
        generationID = UUID()
        operation?.cancel()
        operation = nil
        isScanning = false
    }
}
