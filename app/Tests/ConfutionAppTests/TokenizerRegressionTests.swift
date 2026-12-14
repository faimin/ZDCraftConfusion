import Foundation
import Synchronization
import Testing
@testable import ConfutionApp

/// Independent, deliberately slow reference retained only for short pieces.
/// Its leftmost scan fixes the tie-breaking contract of the original encoder.
private struct ReferenceBPE {
    let ranks: [Data: Int]
    init() throws {
        let resource = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/ConfutionApp/Resources/o200k_base.tiktoken")
        let text = try String(contentsOf: resource, encoding: .utf8)
        ranks = Dictionary(uniqueKeysWithValues: text.split(separator: "\n").map { line in
            let columns = line.split(separator: " ")
            return (Data(base64Encoded: String(columns[0]))!, Int(columns[1])!)
        })
    }
    func countPiece(_ text: String) -> Int {
        let bytes = Data(text.utf8)
        if ranks[bytes] != nil { return 1 }
        var pieces = bytes.map { Data([$0]) }
        while pieces.count > 1 {
            var best: (Int, Int)?
            for index in 0..<(pieces.count - 1) {
                if let rank = ranks[pieces[index] + pieces[index + 1]], rank < (best?.1 ?? Int.max) {
                    best = (index, rank)
                }
            }
            guard let (index, _) = best else { break }
            pieces[index].append(pieces.remove(at: index + 1))
        }
        return pieces.count
    }
}

@Test func tokenizerPreservesReferenceBPECountsAndLeftmostTies() throws {
    let reference = try ReferenceBPE()
    let tokenizer = SourceTokenizer.shared
    #expect(tokenizer.usesExactEncoding)
    // Each is one lexical piece, including repeated equal-rank pairs.
    for piece in ["a", "aaaaaaaaa", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "abababababababababa", "hello", "你好世界", "abcdefghijklmnopqrstuvwxyz", String(repeating: "z", count: 513)] {
        #expect(tokenizer.count(piece) == reference.countPiece(piece), "\(piece.prefix(40))")
    }
    var seed: UInt64 = 0x6f32
    let letters = Array("abcdefz")
    for length in 2...128 {
        var text = ""
        for _ in 0..<length {
            seed = seed &* 6364136223846793005 &+ 1
            text.append(letters[Int(seed % UInt64(letters.count))])
        }
        #expect(tokenizer.count(text) == reference.countPiece(text), "reference mismatch for \(text)")
    }
    #expect(tokenizer.count("hello world") == 2)
    #expect(tokenizer.count("let value = 42\n") == 6)
}

@Test func tokenizerProcessesLargeSingleLexicalPieceWithinBudget() {
    let tokenizer = SourceTokenizer.shared // Load/verify the vocabulary before timing.
    #expect(tokenizer.usesExactEncoding)
    let started = ContinuousClock.now
    let count = tokenizer.count(String(repeating: "a", count: 16_384))
    let elapsed = started.duration(to: .now)
    #expect(count == 2048)
    #expect(elapsed < .seconds(3), "16 KiB piece took \(elapsed); repeated whole-array rescans exceed this budget")
}

@Test(arguments: [2, 32_768])
func tokenizerHonorsCancellationInsidePairInitializationAndMerging(byteCount: Int) throws {
    let tokenizer = SourceTokenizer.shared
    #expect(tokenizer.usesExactEncoding)
    // Two bytes need initialization + final checks. 32 KiB has 128
    // initialization checks: require two more so the final check alone cannot
    // hide missing merge-loop polling. No scheduling or sleeps are involved.
    let checkpoint = byteCount == 2 ? 2 : 130
    let bytes = Data(repeating: 97, count: byteCount)
    var checks = 0
    #expect(throws: CancellationError.self) {
        _ = try tokenizer.countPiece(bytes) {
            checks += 1
            if checks == checkpoint { throw CancellationError() }
        }
    }
    #expect(checks == checkpoint)
}

@Test func sourceChunkerRejectsCancelledTokenCounting() async {
    let task = Task { () -> Bool in
        withUnsafeCurrentTask { $0?.cancel() }
        do {
            _ = try SourceChunker.split(code: "struct Feature {}", path: "Feature.swift", tokenLimit: 100)
            return false
        } catch is CancellationError { return true }
        catch { return false }
    }
    #expect(await task.value)
}

@Test(.timeLimit(.minutes(1))) func tokenizerCancelsDuringLargeLexicalPiece() async throws {
    _ = SourceTokenizer.shared // Exclude vocabulary loading from cancellation latency.
    let (cancellationRequests, publishCancellation) = AsyncStream<@Sendable () -> Void>.makeStream()
    let cancelledAt = Mutex<ContinuousClock.Instant?>(nil)
    let task = Task.detached { () -> Bool in
        // Publish the task handle before starting the computation. Fire its
        // cancellation on a dispatch worker: a synchronous tokenizer can occupy
        // the only cooperative worker and prevent a sleeping Task from waking.
        var requests = cancellationRequests.makeAsyncIterator()
        guard let cancel = await requests.next() else { return false }
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(20), execute: cancel)
        do {
            _ = try SourceTokenizer.shared.countCheckingCancellation(String(repeating: "a", count: 1_048_576))
            return false
        } catch is CancellationError { return true }
        catch { return false }
    }
    publishCancellation.yield {
        cancelledAt.withLock { $0 = .now }
        task.cancel()
    }
    publishCancellation.finish()
    try await withOwnedTestTask(task) {
        #expect(await task.value, "Cancellation must throw rather than return a partial token count")
        if ProcessTestTiming.enabled {
            let started = try #require(cancelledAt.withLock { $0 })
            #expect(started.duration(to: .now) < .seconds(2))
        }
    }
}
