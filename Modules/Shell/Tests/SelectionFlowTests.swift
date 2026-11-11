import Document
import Editing
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class SelectionFlowTests: XCTestCase {
    @MainActor func testSelectionPublishesOnlyCompleteTargetsAndClearKeepsItsForm() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let editing = EditingSession(document: document) { _ in }
        editing.selectionModel.shape = .shell
        editing.selectionModel.thickness = 3
        var values: [EditingSelectionState] = []
        let changed = editing.selectionModel.changed
        editing.selectionModel.changed = {
            changed()
            values.append(editing.selectionModel.selected)
        }
        let a = BlockPosition(x: 1, y: 1, z: 1)
        let b = BlockPosition(x: 7, y: 1, z: 1)
        editing.choose(a, extending: false)
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values.last?.a, a)
        XCTAssertEqual(values.last?.b, a)
        editing.choose(b, extending: true)
        XCTAssertEqual(values.count, 2)
        XCTAssertEqual(values.last?.a, a)
        XCTAssertEqual(values.last?.b, b)
        let entity = try XCTUnwrap(
            WorldEntity.read(
                .list(
                    type: 10,
                    [
                        .compound([
                            "id": .string("minecraft:cow"), "Pos": .list(type: 6, [.double(4.5), .double(2), .double(4.5)]),
                        ])
                    ])
            ).first)
        editing.select(entity)
        XCTAssertEqual(values.count, 3)
        XCTAssertEqual(values.last?.entity, entity)
        XCTAssertEqual(values.last?.a, BlockPosition(x: 4, y: 2, z: 4))
        XCTAssertEqual(values.last?.b, values.last?.a)
        editing.clear()
        XCTAssertEqual(values.count, 4)
        XCTAssertEqual(values.last, EditingSelectionState())
        XCTAssertEqual(editing.selectionModel.shape, .shell)
        XCTAssertEqual(editing.selectionModel.thickness, 3)
        await editing.finish()
    }

    @MainActor func testLatePickingCannotReplaceANewerDirectSelection() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let began = expectation(description: "Selection read began")
        let gate = SelectionReadGate(began: began)
        let column = try XCTUnwrap(AnvilReader(world: world).read(ColumnAddress(x: 0, z: 0)))
        let document = WorldDocument(world: world) { _ in
            await gate.wait()
            return DocumentSource(column: column, digest: Data([1]))
        }
        let editing = EditingSession(document: document) { _ in }
        editing.pick(BlockRay(origin: SIMD3(1.5, 20, 1.5), direction: SIMD3(0, -1, 0)), extending: false)
        let old = editing.selectionModel.picking.task
        await fulfillment(of: [began], timeout: 2)
        let point = BlockPosition(x: 6, y: 4, z: 6)
        editing.choose(point, extending: false)
        await gate.release()
        await old?.value
        await editing.selectionModel.information.wait()
        XCTAssertEqual(editing.selection, BlockSelection(point, point))
        await editing.finish()
    }

    func testSurfaceSkipsAirAndOmittedCells() {
        let air = BlockState(name: "minecraft:air", properties: [:])
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        var lower = [UInt16](repeating: 0, count: 4096)
        var upper = [UInt16](repeating: 0, count: 4096)
        for y in 0..<8 { for i in 0..<256 { lower[y * 256 + i] = 1 } }
        upper[3 + 3 * 16 + 4 * 256] = 1
        upper[5 + 5 * 16 + 9 * 256] = 2
        let column = ChunkColumn(
            address: ColumnAddress(x: 0, z: 0), dataVersion: 3955,
            sections: [
                0: SectionPage(y: 0, palette: [air, stone], indices: lower), 1: SectionPage(y: 1, palette: [air, stone, .omitted], indices: upper),
            ], sourceBytes: 0, fingerprint: 0)
        XCTAssertEqual(column.surface(x: 3, z: 3), 20)
        XCTAssertEqual(column.surface(x: 0, z: 0), 7)
        XCTAssertEqual(column.surface(x: 5, z: 5), 7)
        XCTAssertEqual(column.surface(x: -13, z: 19), 20)
        XCTAssertNil(ChunkColumn(address: ColumnAddress(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0).surface(x: 0, z: 0))
    }

    @MainActor func testClickSelectsOneBlockAndShiftExtendsFromAnchor() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let editing = EditingSession(document: document) { _ in }
        func p(_ x: Int) -> BlockPosition { BlockPosition(x: x, y: 1, z: 1) }
        editing.choose(p(1), extending: false)
        XCTAssertEqual(editing.selection, BlockSelection(p(1), p(1)))
        editing.choose(p(4), extending: true)
        XCTAssertEqual(editing.selection, BlockSelection(p(1), p(4)))
        editing.choose(p(6), extending: true)
        XCTAssertEqual(editing.selection, BlockSelection(p(1), p(6)))
        editing.choose(p(9), extending: false)
        XCTAssertEqual(editing.selection, BlockSelection(p(9), p(9)))
        editing.choose(p(7), extending: true)
        XCTAssertEqual(editing.selection, BlockSelection(p(7), p(9)))
        editing.selectionModel.pickingCorner = false
        editing.choose(p(2), extending: false)
        XCTAssertEqual(editing.cornerA, p(2))
        XCTAssertEqual(editing.cornerB, p(7))
        XCTAssertNil(editing.selectionModel.pickingCorner)
        editing.choose(p(5), extending: false)
        XCTAssertEqual(editing.selection, BlockSelection(p(5), p(5)))
    }
}

private actor SelectionReadGate {
    let began: XCTestExpectation
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var released = false
    private var started = false

    init(began: XCTestExpectation) { self.began = began }

    func wait() async {
        guard !released else { return }
        if !started {
            started = true
            began.fulfill()
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        released = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}
