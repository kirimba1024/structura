import Assets
import Document
import Editing
import Foundation
import Meshing
import Voxel
import WorldModel
import XCTest

@MainActor final class PreparedPlacementCommandTests: XCTestCase {
    func testPasteAndMoveApplyTheReadyCommandDuringContextUploadWithOneUndoAndRedo() async throws {
        for moving in [false, true] {
            let began = expectation(description: "Context upload held")
            let gate = PreparedPlacementUploadGate([2: began])
            let fixture = PreparedPlacementFixture(gate: gate, moving: moving)
            defer { Task { await fixture.finish() } }
            try await fixture.start()
            await fulfillment(of: [began], timeout: 5)
            let shown = try XCTUnwrap(fixture.editing.presentedPreview)
            let command = try XCTUnwrap(shown.edit?.identifier)
            XCTAssertTrue(shown.isPlacementBody)
            XCTAssertTrue(fixture.editing.canApplyPreview)
            fixture.editing.apply()
            await fixture.editing.waitForAction()
            let history = await fixture.editing.document.history()
            XCTAssertEqual(history.entries.count, 1)
            XCTAssertEqual(history.entries.first?.commandID, command)
            let accepted = try await fixture.editing.document.readSelection(fixture.destination)
            XCTAssertTrue(accepted.hasSameBlocks(as: fixture.value))
            XCTAssertEqual(accepted.objects.first?.data["Foreign"], fixture.value.objects.first?.data["Foreign"])
            if moving {
                let removed = try await fixture.editing.document.readSelection(fixture.value.selection(at: .zero))
                XCTAssertTrue(removed.palette.allSatisfy(\.isAir))
            }
            await gate.releaseAll()
            await fixture.editing.previewWork.wait()
            fixture.editing.undo()
            await fixture.editing.waitForAction()
            let undone = try await fixture.editing.document.readSelection(fixture.destination)
            XCTAssertTrue(undone.palette.allSatisfy(\.isAir))
            if moving {
                let restored = try await fixture.editing.document.readSelection(fixture.value.selection(at: .zero))
                XCTAssertTrue(restored.hasSameBlocks(as: fixture.value))
                XCTAssertEqual(restored.objects.first?.data["Foreign"], fixture.value.objects.first?.data["Foreign"])
            }
            fixture.editing.redo()
            await fixture.editing.waitForAction()
            let redone = try await fixture.editing.document.readSelection(fixture.destination)
            XCTAssertTrue(redone.hasSameBlocks(as: fixture.value))
            XCTAssertEqual(redone.objects.first?.data["Foreign"], accepted.objects.first?.data["Foreign"])
            await fixture.finish()
        }
    }

    func testContextBodyRepublishKeepsTheCommandWhileTheFinalUploadWaits() async throws {
        let context = expectation(description: "Context upload held")
        let detailed = expectation(description: "Detailed upload held")
        let gate = PreparedPlacementUploadGate([2: context, 3: detailed])
        let fixture = PreparedPlacementFixture(gate: gate)
        defer { Task { await fixture.finish() } }
        try await fixture.start()
        await fulfillment(of: [context], timeout: 5)
        let command = try XCTUnwrap(fixture.editing.presentedPreview?.edit?.identifier)
        await gate.release(2)
        await fulfillment(of: [detailed], timeout: 5)
        XCTAssertTrue(fixture.editing.presentedPreview?.isPlacementBody == true)
        XCTAssertEqual(fixture.editing.presentedPreview?.edit?.identifier, command)
        fixture.editing.apply()
        await fixture.editing.waitForAction()
        let history = await fixture.editing.document.history()
        XCTAssertEqual(history.entries.first?.commandID, command)
        XCTAssertEqual(history.entries.count, 1)
        await fixture.finish()
    }

    func testCancelAndNewPreviewRejectTheLateContextFailure() async throws {
        let began = expectation(description: "Old context upload held")
        let gate = PreparedPlacementUploadGate([2: began])
        let fixture = PreparedPlacementFixture(gate: gate)
        defer { Task { await fixture.finish() } }
        try await fixture.start()
        await fulfillment(of: [began], timeout: 5)
        let old = try XCTUnwrap(fixture.editing.presentedPreview?.edit?.identifier)
        let oldContext = fixture.editing.placementBodyWork.task
        fixture.editing.cancel()
        XCTAssertNil(fixture.editing.presentedPreview)
        let newer = PlacementPlan(clipboard: fixture.value, origin: .init(x: 48, y: 0, z: 0))
        fixture.editing.replacePreview(.placement(newer), accepting: nil)
        await fixture.editing.previewWork.wait()
        let current = try XCTUnwrap(fixture.editing.presentedPreview?.edit?.identifier)
        XCTAssertNotEqual(current, old)
        await gate.release(2, failing: true)
        await oldContext?.value
        await fixture.editing.placementBodyWork.wait()
        XCTAssertEqual(fixture.editing.presentedPreview?.edit?.identifier, current)
        XCTAssertNil(fixture.editing.previewFailure)
        let history = await fixture.editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await fixture.finish()
    }

    func testMovingThePreviewDropsTheOldCommandAndAcceptsOnlyTheNewPose() async throws {
        let began = expectation(description: "Old pose context held")
        let gate = PreparedPlacementUploadGate([2: began])
        let fixture = PreparedPlacementFixture(gate: gate)
        defer { Task { await fixture.finish() } }
        try await fixture.start()
        await fulfillment(of: [began], timeout: 5)
        let old = try XCTUnwrap(fixture.editing.presentedPreview?.edit?.identifier)
        let oldContext = fixture.editing.placementBodyWork.task
        let target = BlockPosition(x: 48, y: 0, z: 0)
        XCTAssertTrue(fixture.editing.movePreview(to: target))
        XCTAssertNil(fixture.editing.presentedPreview?.edit)
        await gate.releaseAll()
        await fixture.editing.previewWork.wait()
        await oldContext?.value
        let current = try XCTUnwrap(fixture.editing.presentedPreview?.edit?.identifier)
        XCTAssertNotEqual(current, old)
        fixture.editing.apply()
        await fixture.editing.waitForAction()
        let history = await fixture.editing.document.history()
        XCTAssertEqual(history.entries.first?.commandID, current)
        let former = try await fixture.editing.document.readSelection(fixture.destination)
        let placed = try await fixture.editing.document.readSelection(fixture.value.selection(at: target))
        XCTAssertTrue(former.palette.allSatisfy(\.isAir))
        XCTAssertTrue(placed.hasSameBlocks(as: fixture.value))
        await fixture.finish()
    }

    func testChangedSourceRefusesTheReadyCommandBeforeAnyDataOrHistoryChange() async throws {
        let began = expectation(description: "Prepared source held")
        let gate = PreparedPlacementUploadGate([2: began])
        let fixture = PreparedPlacementFixture(gate: gate)
        defer { Task { await fixture.finish() } }
        try await fixture.start()
        await fulfillment(of: [began], timeout: 5)
        XCTAssertNotNil(fixture.editing.presentedPreview?.edit)
        await fixture.source.change()
        fixture.editing.apply()
        await fixture.editing.waitForAction()
        let history = await fixture.editing.document.history()
        let status = await fixture.editing.document.status()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertFalse(status.isDirty)
        let actual = try await fixture.editing.document.readSelection(fixture.destination)
        XCTAssertTrue(actual.palette.allSatisfy(\.isAir))
        await fixture.finish()
    }
}

@MainActor struct PreparedPlacementFixture {
    let editing: EditingSession
    let source: PreparedPlacementSource
    let gate: PreparedPlacementUploadGate
    let value: BlockClipboard
    let moving: Bool
    let origin = BlockPosition(x: 32, y: 0, z: 0)
    var destination: BlockSelection { value.selection(at: origin) }

    init(gate: PreparedPlacementUploadGate, moving: Bool = false, size: SIMD3<Int> = SIMD3(3, 2, 3)) {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let barrel = BlockState(name: "minecraft:barrel", properties: ["facing": "up", "open": "false"])
        let data = NBT.compound([
            "id": .string("minecraft:barrel"), "x": .int(0), "y": .int(0), "z": .int(0), "Items": .list(type: 10, []),
            "Foreign": .compound(["Short": .short(7), "Long": .long(9_007_199_254_740_993), "Bytes": .bytes(Data([0, 255]))]),
        ])
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        indices[0] = 1
        value = BlockClipboard(dataVersion: 3955, size: size, palette: [stone, barrel], indices: indices, objects: [.init(position: .zero, data: data)])
        source = PreparedPlacementSource(seed: moving ? value : nil)
        let source = source
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/prepared-placement")) { await source.read($0) }
        editing = EditingSession(document: document, showPreview: { try await gate.prepare($0) }, changed: { _ in })
        editing.exportMaterials = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0, "barrel": 0])
        editing.setApplyImmediately(false)
        self.gate = gate
        self.moving = moving
    }

    func start() async throws {
        let captured = moving ? try await editing.document.readSelection(SelectionRequest(selection: value.selection(at: .zero))) : nil
        editing.replacePreview(.placement(PlacementPlan(clipboard: captured?.value ?? value, origin: origin, source: captured)), accepting: nil)
    }

    func finish() async {
        await gate.releaseAll()
        await editing.finish()
    }
}

actor PreparedPlacementSource {
    private let seed: BlockClipboard?
    private let light: [Int: SavedLightSection]
    private var version: UInt8 = 1
    private(set) var reads = 0

    init(seed: BlockClipboard?) {
        self.seed = seed
        let zero = Data(count: 2048)
        light = Dictionary(uniqueKeysWithValues: (-4...20).map { ($0, SavedLightSection(sky: zero, block: zero)) })
    }

    func read(_ address: ColumnAddress) -> DocumentSource {
        reads += 1
        var sections: [Int: SectionPage] = [:]
        var objects: [BlockEntity] = []
        if let seed, address == .init(x: 0, z: 0) {
            var indices = [UInt16](repeating: 0, count: 4096)
            for y in 0..<seed.size.y {
                for z in 0..<seed.size.z {
                    for x in 0..<seed.size.x { indices[x + z * 16 + y * 256] = UInt16(seed.indices[x + z * seed.size.x + y * seed.size.x * seed.size.z]) + 1 }
                }
            }
            sections = [0: SectionPage(y: 0, palette: [.air] + seed.palette, indices: indices)]
            objects = seed.objects
        }
        let column = ChunkColumn(
            address: address, dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: 0, blockEntities: objects, light: light)
        return DocumentSource(column: column, digest: Data([version]))
    }

    func change() { version += 1 }
}

actor PreparedPlacementUploadGate {
    private let held: [Int: XCTestExpectation]
    private var count = 0
    private var released = Set<Int>()
    private var failed = Set<Int>()
    private var waiters: [Int: CheckedContinuation<Void, Never>] = [:]

    init(_ held: [Int: XCTestExpectation]) { self.held = held }

    func prepare(_ geometry: PreviewGeometry?) async throws -> PreparedPreview? {
        guard let geometry else { return nil }
        count += 1
        let index = count
        if let expectation = held[index], !released.contains(index) {
            expectation.fulfill()
            await withCheckedContinuation { waiters[index] = $0 }
        }
        if failed.contains(index) { throw WorldError.invalid("Held context upload failed") }
        return PreparedPreview(origin: geometry.origin)
    }

    func release(_ index: Int, failing: Bool = false) {
        released.insert(index)
        if failing { failed.insert(index) }
        waiters.removeValue(forKey: index)?.resume()
    }

    func releaseAll() {
        released.formUnion(held.keys)
        let pending = Array(waiters.values)
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}
