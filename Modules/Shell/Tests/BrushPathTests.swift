import Assets
import Document
import Formats
import Meshing
import Synchronization
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Editing

@MainActor final class BrushPathTests: XCTestCase {
    func testBlockedReadKeepsEveryTurnAndTheReleasePointWithOneUndo() async throws {
        for tool in [PointerTool.paint, .erase] {
            for immediate in [false, true] {
                try await checkBurst(tool: tool, immediate: immediate)
            }
        }
    }

    private func checkBurst(tool: PointerTool, immediate: Bool) async throws {
        let began = expectation(description: "Stroke source read held")
        let gate = BrushPathReadGate(began)
        let fixture = try BrushPathFixture(gate: gate)
        let editing = fixture.editing
        editing.brushModel.pointerTool = tool
        editing.brushModel.applyImmediately = immediate
        editing.beginStroke(fixture.ray(8, 8))
        await fulfillment(of: [began], timeout: 3)
        editing.sampleStroke(fixture.ray(24, 8))
        editing.sampleStroke(fixture.ray(24, 24))
        editing.releaseStroke(fixture.ray(8, 24))
        XCTAssertTrue(editing.brushModel.strokeActive)
        await gate.release()
        await editing.waitForStroke()
        await editing.previewWork.wait()
        await editing.waitForAction()
        XCTAssertFalse(editing.brushModel.strokeActive)
        XCTAssertEqual(editing.strokeSamples.storageBytes, 0)
        if !immediate {
            XCTAssertEqual(try editing.preview?.validatedEdits().first?.cells, fixture.expected)
            let before = await editing.document.history()
            XCTAssertTrue(before.entries.isEmpty)
            editing.apply()
            await editing.waitForAction()
        }
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1, editing.statusModel.message)
        XCTAssertEqual(history.cursor, 1)
        let changed = AsyncTestCheckpoint(try await editing.document.readSelection(fixture.area))
        fixture.verify(changed.value, cells: fixture.expected, state: tool == .paint ? "minecraft:dirt" : "minecraft:air")
        if !immediate { XCTAssertEqual(fixture.previews.count, 1) }
        editing.undo()
        await editing.waitForAction()
        let restored = AsyncTestCheckpoint(try await editing.document.readSelection(fixture.area))
        fixture.verify(restored.value, cells: [], state: "minecraft:stone")
        editing.redo()
        await editing.waitForAction()
        let redone = AsyncTestCheckpoint(try await editing.document.readSelection(fixture.area))
        fixture.verify(redone.value, cells: fixture.expected, state: tool == .paint ? "minecraft:dirt" : "minecraft:air")
        await editing.finish()
    }

    func testCancelAndRestartRejectTheOldReadAndQueuedTurns() async throws {
        let began = expectation(description: "Cancelled source read held")
        let gate = BrushPathReadGate(began)
        let fixture = try BrushPathFixture(gate: gate)
        let editing = fixture.editing
        editing.beginStroke(fixture.ray(8, 8))
        await fulfillment(of: [began], timeout: 3)
        editing.sampleStroke(fixture.ray(24, 8))
        editing.sampleStroke(fixture.ray(24, 24))
        editing.releaseStroke()
        editing.cancelStroke()
        editing.beginStroke(fixture.ray(40, 40))
        editing.releaseStroke()
        await gate.release()
        await editing.waitForStroke()
        await editing.previewWork.wait()
        let expected: Set<BlockPosition> = [.init(x: 40, y: 0, z: 40)]
        XCTAssertEqual(try editing.preview?.validatedEdits().first?.cells, expected)
        editing.apply()
        await editing.waitForAction()
        let value = AsyncTestCheckpoint(try await editing.document.readSelection(fixture.area))
        fixture.verify(value.value, cells: expected, state: "minecraft:dirt")
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        await editing.finish()
    }

    func testInputOverflowCancelsTheWholeUnacceptedStroke() async throws {
        let fixture = try BrushPathFixture()
        let editing = fixture.editing
        editing.brushModel.applyImmediately = true
        editing.beginStroke(fixture.ray(8, 8))
        for _ in 0..<BrushStrokeSamples.capacity { editing.sampleStroke(fixture.ray(24, 24)) }
        await editing.waitForStroke()
        await editing.previewWork.wait()
        await editing.waitForAction()
        XCTAssertFalse(editing.brushModel.strokeActive)
        XCTAssertEqual(editing.strokeSamples.count, 0)
        XCTAssertEqual(editing.strokeSamples.storageBytes, 0)
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.statusModel.message.contains("queue is full"), editing.statusModel.message)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        let value = AsyncTestCheckpoint(try await editing.document.readSelection(fixture.area))
        fixture.verify(value.value, cells: [], state: "minecraft:stone")
        await editing.finish()
    }

    func testTheFootprintMovesWhileExactPreviewUploadIsHeld() async throws {
        for tool in [PointerTool.paint, .erase] { try await heldOutline(tool: tool) }
    }

    private func heldOutline(tool: PointerTool) async throws {
        let began = expectation(description: "Exact preview upload held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try BrushPathFixture(previewGate: gate)
        let editing = fixture.editing
        editing.choosePointerTool(tool)
        editing.beginStroke(fixture.ray(8, 8))
        await editing.waitForStroke()
        await fulfillment(of: [began], timeout: 3)
        editing.sampleStroke(fixture.ray(24, 8))
        editing.sampleStroke(fixture.ray(24, 24))
        editing.releaseStroke(fixture.ray(8, 24))
        await editing.waitForStroke()
        XCTAssertEqual(editing.strokeOutline?.footprint, Set(fixture.expected.map { SIMD2($0.x, $0.z) }))
        let outline = try XCTUnwrap(editing.strokeOutline)
        XCTAssertEqual(outline.shape, .volume)
        XCTAssertEqual(outline.erase, tool == .erase)
        XCTAssertEqual(Set(outline.lines.map(\.y)), [0, 1])
        XCTAssertNil(editing.presentedPreview)
        let unchanged = await editing.document.history()
        XCTAssertTrue(unchanged.entries.isEmpty)
        await gate.release()
        await editing.previewWork.wait()
        XCTAssertEqual(try editing.preview?.validatedEdits().first?.cells, fixture.expected)
        XCTAssertNil(editing.strokeOutline)
        editing.apply()
        await editing.waitForAction()
        let changed = AsyncTestCheckpoint(try await editing.document.readSelection(fixture.area))
        fixture.verify(changed.value, cells: fixture.expected, state: tool == .erase ? "minecraft:air" : "minecraft:dirt")
        await editing.finish()
    }

    func testSampleBatchesAreBoundedAndPreserveTheirOrderAfterCompaction() {
        var input = BrushStrokeSamples()
        var observed: [Int] = []
        for offset in 0..<8 {
            for index in 0..<500 {
                let ray = BlockRay(origin: SIMD3(Double(offset * 500 + index), 20, 0), direction: SIMD3(0, -1, 0))
                XCTAssertTrue(input.append(ray))
            }
            for _ in 0..<5 {
                let batch = input.take() ?? []
                XCTAssertLessThanOrEqual(batch.count, BrushStrokeSamples.batchSize)
                observed += batch.map { Int($0.origin.x) }
            }
        }
        while let batch = input.take() { observed += batch.map { Int($0.origin.x) } }
        XCTAssertEqual(observed, Array(0..<4000))
        XCTAssertEqual(input.count, 0)
    }
}

@MainActor final class BrushPathFixture {
    let editing: EditingSession
    let area = BlockSelection(.zero, .init(x: 63, y: 1, z: 63))
    let previews = BrushPathPreviewCounter()
    var expected: Set<BlockPosition> {
        Set(
            (8...24).flatMap { x in [BlockPosition(x: x, y: 0, z: 8), .init(x: x, y: 0, z: 24)] }
                + (8...24).map { BlockPosition(x: 24, y: 0, z: $0) })
    }

    init(gate: BrushPathReadGate? = nil, previewGate: BrushPathReadGate? = nil, changeGate: BrushPathReadGate? = nil) throws {
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(64, 2, 64),
            palette: [.air, BlockState(name: "minecraft:stone", properties: [:])],
            indices: [UInt32](repeating: 1, count: 4096) + [UInt32](repeating: 0, count: 4096), objects: [])
        let columns = try ClipboardColumns.build(value)
        let previews = previews
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/brush-path/" + UUID().uuidString)) { address in
            if let gate { await gate.wait() }
            return columns[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        editing = EditingSession(
            document: document,
            showPreview: { geometry in
                if geometry != nil {
                    previews.record()
                    if let previewGate { await previewGate.wait() }
                }
                return nil
            }
        ) { _ in
            if let changeGate { await changeGate.wait() }
        }
        editing.exportMaterials = MaterialLibrary(
            textures: ["stone", "dirt"].map { TexturePixels(name: $0, rgba: [UInt8](repeating: 255, count: 1024)) }, layers: ["stone": 0, "dirt": 1])
        editing.brushModel.pointerTool = .paint
        editing.brushModel.placeBlocks = false
        editing.materialModel.blockIdentifier = "minecraft:dirt"
    }

    func ray(_ x: Int, _ z: Int) -> BlockRay { BlockRay(origin: SIMD3(Double(x) + 0.5, 20, Double(z) + 0.5), direction: SIMD3(0, -1, 0)) }

    func verify(_ value: BlockClipboard, cells: Set<BlockPosition>, state: String, file: StaticString = #filePath, line: UInt = #line) {
        for z in 0..<64 {
            for x in 0..<64 {
                let point = BlockPosition(x: x, y: 0, z: z)
                let expected = cells.contains(point) ? state : "minecraft:stone"
                guard value.state(point)?.name == expected else { return XCTFail("Unexpected block at " + String(describing: point), file: file, line: line) }
                XCTAssertEqual(value.state(point + SIMD3(0, 1, 0))?.name, "minecraft:air", file: file, line: line)
            }
        }
    }
}

final class BrushPathPreviewCounter: Sendable {
    private let value = Mutex(0)
    var count: Int { value.withLock { $0 } }
    func record() { value.withLock { $0 += 1 } }
}

actor BrushPathReadGate {
    private let began: XCTestExpectation
    private var entered = false
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    init(_ began: XCTestExpectation) { self.began = began }
    func wait() async {
        if !entered {
            entered = true
            began.fulfill()
        }
        if !released { await withCheckedContinuation { waiters.append($0) } }
    }
    func release() {
        released = true
        let pending = waiters
        waiters = []
        for waiter in pending { waiter.resume() }
    }
}
