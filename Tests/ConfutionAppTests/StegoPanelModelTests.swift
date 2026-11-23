import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

@MainActor struct StegoPanelModelTests {
    @Test func applicationRequiresReviewAndInputChangesInvalidateApproval() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII=")!
        let url = root.appendingPathComponent("asset.png")
        try png.write(to: url)
        let payload = root.appendingPathComponent("input.bin")
        try Data("payload".utf8).write(to: payload)
        let store = ChangeStore(storageDirectory: root.appendingPathComponent("backups"))
        let model = StegoPanelModel(changeStore: store)
        model.generateKey()
        try await model.load(url, asCarrier: true)
        try await model.load(payload, asCarrier: false)
        await model.embed()
        await model.prepareApplication(root: root, paths: ["asset.png"])
        let stale = try #require(model.applicationApproval)
        #expect(try Data(contentsOf: url) == png)
        model.keyText = StegoContainer.generateKey().base64EncodedString()
        await model.confirmApplication(stale)
        #expect(try Data(contentsOf: url) == png)
        await model.embed()
        await model.prepareApplication(root: root, paths: ["asset.png"])
        let approval = try #require(model.applicationApproval)
        await model.confirmApplication(approval)
        let transaction = try #require(model.lastTransaction)
        #expect(try Data(contentsOf: url) != png)
        try await store.restore(transactionID: transaction)
        #expect(try Data(contentsOf: url) == png)
    }
    @Test func multiCarrierWorkflowExportsEachShardAndClearsOnKeyChange() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII=")!
        let urls = (0..<3).map { dir.appendingPathComponent("carrier-\($0).png") }
        for url in urls { try png.write(to: url) }
        let payload = Data("multi carrier payload".utf8)
        let payloadURL = dir.appendingPathComponent("input.bin")
        try payload.write(to: payloadURL)
        let model = StegoPanelModel()
        model.generateKey()
        let key = try #require(Data(base64Encoded: model.keyText))
        try await model.loadCarriers(urls)
        try await model.load(payloadURL, asCarrier: false)
        await model.embedShards()
        #expect(model.shardOutputs.count == 3)
        let outputs = model.shardOutputs
        for index in 0..<3 {
            model.selectShard(index)
            #expect(model.output == outputs[index])
        }
        let frames = try outputs.map { try PNGCarrier.extract(from: $0) }
        #expect(try StegoContainer.open(StegoShard.join(frames), key: key) == payload)
        for (index, url) in urls.enumerated() { try outputs[index].write(to: url) }
        try await model.loadCarriers(urls.reversed())
        await model.extractShards()
        #expect(model.output == payload)
        #expect(!model.outputIsPNG)
        await #expect(throws: StegoError.self) { try await model.loadCarriers([urls[0]]) }
        #expect(model.output == nil)
        #expect(model.shardOutputs.isEmpty)
        #expect(model.carriers.isEmpty)
        model.keyText = "changed"
        #expect(model.output == nil)
        #expect(model.shardOutputs.isEmpty)
    }

    @Test func changingKeyDuringProcessingCannotPublishOldKeyOutput() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // PNG fixture from the pure carrier tests, with valid chunk CRCs.
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII=")!
        let source = dir.appendingPathComponent("carrier.png")
        try png.write(to: source)
        let payload = dir.appendingPathComponent("payload.bin")
        try Data("private payload".utf8).write(to: payload)
        let model = StegoPanelModel()
        try await model.load(source, asCarrier: true)
        try await model.load(payload, asCarrier: false)
        model.generateKey()
        let edit = Task { @MainActor in model.keyText = StegoContainer.generateKey().base64EncodedString() }
        await model.embed()
        await edit.value
        #expect(model.output == nil)
    }

    @Test func keyGenerationAndInputChangeInvalidateExportAndNeverPersistKey() async throws {
        let model = StegoPanelModel()
        model.generateKey()
        #expect(Data(base64Encoded: model.keyText)?.count == 32)
        let old = model.keyText
        model.generateKey()
        #expect(model.keyText != old)
        // Authentication failure or unsupported carrier must not export anything.
        await model.extract()
        #expect(model.output == nil)
        model.keyText = "not a key"
        await model.embed()
        #expect(model.output == nil)
        model.clear()
        #expect(model.keyText.isEmpty)
        #expect(model.output == nil)
        #expect(model.carrier == nil)
        #expect(model.payload == nil)
    }
}
