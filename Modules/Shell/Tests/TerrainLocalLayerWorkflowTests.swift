import Document
import Editing
import Formats
import Meshing
import Streaming
import Voxel
import WorldFiles
import WorldModel
import XCTest

@MainActor final class TerrainLocalLayerWorkflowTests: XCTestCase {
    func testPreviewGestureKeepsItsFirstLayerAndANewGestureCanChooseTheRoof() async throws {
        try await verify(immediate: false)
    }

    func testImmediateGestureKeepsItsFirstLayerAndANewGestureCanChooseTheRoof() async throws {
        try await verify(immediate: true)
    }

    private func verify(immediate: Bool) async throws {
        let fixture = try LocalTerrainFixture()
        defer { fixture.remove() }
        let editing = fixture.editing
        await editing.refreshStatus()
        editing.choosePointerTool(.terrain)
        editing.brushModel.terrainOperation = .raise
        editing.brushModel.brushRadius = 0
        editing.brushModel.terrainShape = .disk
        editing.brushModel.terrainAmount = 1
        editing.brushModel.moveWithTerrain = false
        editing.setApplyImmediately(immediate)
        let selection = editing.selectionRequest
        let before = try await fixture.snapshot()
        editing.beginStroke(fixture.ray(x: 1.5, y: 8.5))
        await editing.waitForStroke()
        editing.sampleStroke(fixture.ray(x: 2.5, y: 14.5))
        await editing.waitForStroke()
        editing.releaseStroke()
        await fixture.finishGesture(immediate: immediate)
        let raised = try await fixture.snapshot()
        for x in [1, 2] {
            XCTAssertEqual(raised.state(.init(x: x, y: 5, z: 1))?.name, "minecraft:netherrack")
            for y in 10...12 { XCTAssertEqual(raised.state(.init(x: x, y: y, z: 1))?.name, "minecraft:netherrack") }
        }
        XCTAssertEqual(editing.selectionRequest, selection)
        let firstHistory = await editing.document.history()
        XCTAssertEqual(firstHistory.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = try await fixture.snapshot()
        fixture.assertContent(restored, equals: before)
        XCTAssertEqual(restored.objects, before.objects)
        editing.redo()
        await editing.waitForAction()
        editing.brushModel.terrainOperation = .lower
        editing.beginStroke(fixture.ray(x: 1.5, y: 14.5))
        await editing.waitForStroke()
        editing.releaseStroke()
        await fixture.finishGesture(immediate: immediate)
        let roof = try await fixture.snapshot()
        XCTAssertEqual(roof.state(.init(x: 1, y: 12, z: 1)), BlockState.air)
        XCTAssertEqual(roof.state(.init(x: 1, y: 5, z: 1))?.name, "minecraft:netherrack")
        editing.undo()
        await editing.waitForAction()
        _ = try await editing.document.save()
        let saved = try StructureSource(file: fixture.file).clipboard
        fixture.assertContent(saved, equals: raised)
        XCTAssertEqual(saved.objects.first?.position, fixture.original.objects.first?.position)
        XCTAssertEqual(saved.objects.first?.data["CustomRoof"], .long(99))
        XCTAssertEqual(saved.objects.first?.data["Empty"], .list(type: 8, []))
        await editing.finish()
    }
}

@MainActor private final class LocalTerrainFixture {
    let directory: URL
    let file: URL
    let original: BlockClipboard
    let editing: EditingSession
    let bounds: BlockSelection

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appendingPathComponent("layers.nbt")
        let size = SIMD3(5, 16, 5)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for z in 0..<5 {
            for x in 0..<5 {
                for y in 0...4 { indices[x + z * 5 + y * 25] = 1 }
                for y in 10...12 { indices[x + z * 5 + y * 25] = 1 }
            }
        }
        let chest = BlockPosition(x: 3, y: 11, z: 3)
        indices[chest.x + chest.z * 5 + chest.y * 25] = 2
        original = BlockClipboard(
            dataVersion: 3955, size: size,
            palette: [.air, BlockState(name: "minecraft:netherrack", properties: [:]), BlockState(name: "minecraft:chest", properties: [:])],
            indices: indices,
            objects: [BlockEntity(position: chest, data: .compound(["id": .string("minecraft:chest"), "CustomRoof": .long(99), "Empty": .list(type: 8, [])]))])
        try StructureFormat.write(original, to: file)
        let source = try StructureSource(file: file)
        let store = WorldStore(world: file, structure: source)
        bounds = source.bounds
        let document = WorldDocument(world: file, bounds: bounds, persistence: DocumentPersistence.structure(source)) { try await store.documentSource($0) }
        editing = EditingSession(document: document, structure: source, height: WorldHeight(minimum: 0, height: 16)) { _ in }
    }

    func ray(x: Double, y: Double) -> BlockRay {
        var ray = BlockRay(origin: SIMD3(x, y, 1.5), direction: SIMD3(0, -1, 0))
        ray.terrain = true
        return ray
    }

    func snapshot() async throws -> BlockClipboard { try await editing.document.copy(bounds, id: UUID()) }

    func finishGesture(immediate: Bool) async {
        await editing.waitForAction()
        await editing.previewWork.wait()
        if !immediate {
            XCTAssertNotNil(editing.preview, editing.statusModel.message)
            editing.apply()
            await editing.waitForAction()
        }
        XCTAssertNil(editing.preview, editing.statusModel.message)
    }

    func assertContent(_ actual: BlockClipboard, equals expected: BlockClipboard) {
        XCTAssertEqual(actual.size, expected.size)
        for y in 0..<expected.size.y {
            for z in 0..<expected.size.z {
                for x in 0..<expected.size.x {
                    let point = BlockPosition(x: x, y: y, z: z)
                    XCTAssertEqual(actual.state(point), expected.state(point))
                }
            }
        }
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }
}
