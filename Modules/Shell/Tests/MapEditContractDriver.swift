import Assets
import Document
import Formats
import Maps
import MapsCore
import Meshing
import Streaming
import Voxel
import WorldFiles
import WorldModel
import XCTest

@MainActor final class MapEditContractDriver {
    let document: WorldDocument
    let maps = MapSession()
    let cache: MapProjectionCache
    private let root: URL
    private let file: URL
    private let original: Data
    private let store: WorldStore
    private let materials: MaterialLibrary
    private let frames: MapEditContractFrames
    private let worker: WorldMap
    private var ticket: UInt64 = 0

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("structura-map-contract-" + UUID().uuidString)
        self.root = root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("structure.nbt")
        self.file = file
        let stone = try BlockCatalog.resolve("stone")
        let gold = try BlockCatalog.resolve("gold_block")
        var indices = [UInt32](repeating: 0, count: 4096)
        for z in 0..<16 { for x in 0..<16 { indices[x + z * 16 + 256] = 1 } }
        indices[2 + 2 * 16 + 6 * 256] = 2
        try StructureFormat.write(
            BlockClipboard(
                dataVersion: 3955, size: SIMD3(repeating: 16), palette: [.air, stone, gold],
                indices: indices, objects: []), to: file)
        original = try Data(contentsOf: file)
        let source = try StructureSource(file: file)
        let store = WorldStore(world: file, structure: source)
        self.store = store
        document = WorldDocument(world: file, bounds: source.bounds, persistence: DocumentPersistence.structure(source)) {
            try await store.documentSource($0)
        }
        let frames = MapEditContractFrames()
        let materials = MaterialLibrary(textures: [], layers: [:])
        let cache = MapProjectionCache()
        self.materials = materials
        self.cache = cache
        self.frames = frames
        worker = WorldMap(
            store: store, materials: materials, height: WorldHeight(minimum: 0, height: 16),
            localPresentation: true, projections: cache
        ) { frames.frame = $0 }
    }

    func open() async throws {
        let bounds = await document.bounds
        await maps.connect(
            store: store, materials: materials, height: WorldHeight(minimum: 0, height: 16),
            document: document, bounds: bounds)
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
        maps.shown = true
        maps.chooseMode(.slice)
        maps.selectProjection(.top)
    }

    func render(plane: Int) async throws -> MapFrame {
        maps.setPlane(plane)
        maps.update(position: SIMD3(8, 8, 8), sideVisible: false, force: true)
        await maps.waitUntilIdle()
        let frame = try XCTUnwrap(maps.frame)
        let geometry = try XCTUnwrap(frame.geometry)
        let view = await document.snapshot()
        XCTAssertEqual(frame.documentRevision, view.revision)
        XCTAssertEqual(geometry.mode, .slice)
        XCTAssertEqual(geometry.plane, plane)
        try await equivalent(frame)
        ticket += 1
        frames.frame = nil
        await worker.update(geometry: geometry, view: view, revision: ticket, includeMarkers: false)
        await worker.waitUntilIdle()
        let delivered = try XCTUnwrap(frames.frame)
        XCTAssertEqual(delivered.documentRevision, view.revision)
        try await equivalent(delivered)
        return delivered
    }

    private func equivalent(_ frame: MapFrame) async throws {
        let geometry = try XCTUnwrap(frame.geometry)
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in geometry.columns { columns[address] = try await document.column(address) }
        let expected = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
        XCTAssertEqual(frame.pixels, expected.pixels)
        XCTAssertEqual(frame.depths, expected.depths)
        let count = geometry.width * geometry.height
        XCTAssertEqual(frame.known ?? Data(repeating: 255, count: count), expected.known ?? Data(repeating: 255, count: count))
    }

    func fill() async throws {
        let selection = BlockSelection(BlockPosition(x: 6, y: 6, z: 6), BlockPosition(x: 9, y: 7, z: 9))
        await maps.documentChanged(try await document.fill(selection, with: BlockCatalog.resolve("gold_block"), id: UUID()))
    }

    func undo() async throws { await maps.documentChanged(try await document.undo(id: UUID())) }
    func redo() async throws { await maps.documentChanged(try await document.redo(id: UUID())) }

    func cacheKey(_ frame: MapFrame) async throws -> (MapGeometry, DocumentDependencies, UInt64) {
        let geometry = try XCTUnwrap(frame.geometry)
        return (geometry, try XCTUnwrap(frame.dependencies), await store.cartographySignature(geometry.columns))
    }

    func verifyOriginalFile() throws { XCTAssertEqual(try Data(contentsOf: file), original) }

    func close() async {
        await maps.retire().value
        await worker.finish()
        try? FileManager.default.removeItem(at: root)
    }
}

@MainActor private final class MapEditContractFrames {
    var frame: MapFrame?
}
