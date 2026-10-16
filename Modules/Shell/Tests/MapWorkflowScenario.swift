import Maps
import Voxel
import Meshing
import MapsCore
import Assets
import WorldModel
import Document
import WorldFiles
import Streaming
@testable import WorldModel
import XCTest
@testable import Shell

@MainActor final class MapWorkflowScenario {
    let fixture: ScenarioFixture
    let store: WorldStore
    let document: WorldDocument
    let maps = MapSession()
    let point = BlockPosition(x: 8,y: 5,z: 8)
    let ore = BlockState(name: "minecraft:diamond_ore",properties: [:])
    let glass = BlockState(name: "minecraft:glass",properties: [:])
    private var reads = 0
    private var decodes = 0

    init() async throws {
        let entity: NBT = .compound(["id":.string("minecraft:pig"),"UUID":.ints([1,2,3,4]),
            "Pos":.list(type: 6,[.double(8.5),.double(10),.double(8.5)])])
        fixture = try ScenarioFixture(size: SIMD3(16,16,16),entities: [entity])
        let source = try StructureSource(file: fixture.file)
        store = WorldStore(world: fixture.file,structure: source)
        let store = store
        document = WorldDocument(world: fixture.file,
            bounds: source.bounds) { try await store.documentSource($0) }
                _ = try await document.fill(BlockSelection(point,point),with: ore,id: UUID())
        await maps.connect(store: store,materials: ScenarioFixture.materials,height: .overworld,document: document,bounds: source.bounds)
        maps.update(position: SIMD3(8,8,8),sideVisible: true)
        await maps.waitUntilIdle()
        let statistics = await store.statistics()
        reads = statistics.reads; decodes = statistics.decodes
    }

    func modes() async throws -> [MapFrame] {
        maps.shown = true
        var frames: [MapFrame] = []
        for mode in [MapMode.surface,.slice,.projection,.isometric] {
            maps.chooseMode(mode)
            await maps.waitUntilIdle()
            let frame = try XCTUnwrap(maps.frame)
            frames.append(frame)
            let identifier = frame.renderID
            maps.zoom(1.2,anchor: SIMD2(0.25,0.75))
            maps.pan(CGSize(width: 16,height: 8),size: CGSize(width: 800,height: 600))
            await maps.waitUntilIdle()
            XCTAssertEqual(maps.frame?.renderID,identifier)
        }
        return frames
    }

    func verifyModes(_ frames: [MapFrame]) async throws {
        XCTAssertEqual(frames.count,4)
        for (index,frame) in frames.enumerated() {
            XCTAssertTrue(frame.isComplete)
            XCTAssertFalse(frame.isApproximate)
            XCTAssertEqual(frame.geometry?.mode,[MapMode.surface,.slice,.projection,.surface][index])
            XCTAssertEqual(frame.depths?.filter { $0 >= 0 }.count,256)
            XCTAssertEqual(frame.entities.compactMap { $0.entity?.id },["minecraft:pig"])
            let geometry = try XCTUnwrap(frame.geometry)
            let expected = index == 0 || index == 3 ? BlockPosition(x: 8,y: 15,z: 8) : BlockPosition(x: 8,y: 5,z: 8)
            try verifyHit(frame,geometry: geometry,expected: expected)
        }
        XCTAssertEqual(frames.first?.pixels,frames.last?.pixels)
        XCTAssertEqual(frames.first?.known,frames.last?.known)
        try await verifyNoIO()
    }

    func filterAndEdit() async throws -> [MapFrame] {
        maps.shown = true
        maps.chooseMode(.projection)
        maps.selectProjection(.top)
        maps.setBlockFilter(.init(family: .ores))
        await maps.waitUntilIdle()
        let before = try XCTUnwrap(maps.frame)
        try await replaceBlock()
        let removed = try XCTUnwrap(maps.frame)
        maps.setBlockFilter(.init(family: .specific,value: glass.name))
        await maps.waitUntilIdle()
        let replaced = try XCTUnwrap(maps.frame)
        try await restoreBlock()
        return [before,removed,replaced,try XCTUnwrap(maps.frame)]
    }

    func verifyFilterAndEdit(_ frames: [MapFrame]) async throws {
        try verifyEditedFrames(frames)
        try await verifyRestoredBlock()
        try await verifyNoIO()
    }

    private func replaceBlock() async throws {
        let change = try await document.fill(BlockSelection(point,point),with: glass,id: UUID())
        await maps.documentChanged(change)
        maps.update(position: SIMD3(8,8,8),sideVisible: true,force: true)
        await maps.waitUntilIdle()
    }

    private func restoreBlock() async throws {
        let change = try await document.undo(id: UUID())
        await maps.documentChanged(change)
        maps.setBlockFilter(.init(family: .ores))
        maps.update(position: SIMD3(8,8,8),sideVisible: true,force: true)
        await maps.waitUntilIdle()
    }

    private func verifyEditedFrames(_ frames: [MapFrame]) throws {
        XCTAssertEqual(frames.count,4)
        for (index,frame) in frames.enumerated() {
            XCTAssertTrue(frame.isComplete)
            XCTAssertEqual(frame.depths?.filter { $0 >= 0 }.count,index == 1 ? 0 : 1)
            if index != 1 { try verifyHit(frame,geometry: XCTUnwrap(frame.geometry),expected: point) }
        }
        XCTAssertEqual(frames.first?.pixels,frames.last?.pixels)
        XCTAssertEqual(frames.first?.depths,frames.last?.depths)
        XCTAssertEqual(frames.first?.known,frames.last?.known)
    }

    private func verifyRestoredBlock() async throws {
        let restored = try await document.readSelection(BlockSelection(point,point))
        XCTAssertEqual(restored.state(.zero),ore)
    }

    private func verifyHit(_ frame: MapFrame,geometry: MapGeometry,expected: BlockPosition) throws {
        let coordinate = geometry.coordinate(expected)
        let picked = frame.exactPosition(x: (Double(coordinate.x)+0.5)/Double(geometry.width),
            z: (Double(coordinate.y)+0.5)/Double(geometry.height))
        XCTAssertEqual(picked,expected)
    }

    private func verifyNoIO() async throws {
        let statistics = await store.statistics()
        XCTAssertEqual(statistics.reads,reads); XCTAssertEqual(statistics.decodes,decodes)
    }

    func counters() async -> [String:Int] {
        let statistics = await store.statistics()
        return ["new_reads":statistics.reads-reads,"new_decodes":statistics.decodes-decodes,"known_source_columns":1]
    }

    func finish() async { await maps.retire().value; fixture.remove() }
}
