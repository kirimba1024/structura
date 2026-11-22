import Analysis
import Document
import Formats
import Meshing
import WorldModel
import XCTest

@MainActor final class ProjectionVolumeTests: XCTestCase {
    func testProtectedAirRemainsDistinctFromBuildingBlocks() throws {
        let source = courtyard()
        let sheet = try SelectionProjections.render(source, origin: .zero, materials: nil, coloring: .blocks, layers: [.envelope], scope: .structure)
        let overlay = try XCTUnwrap(sheet.volumeOverlay)
        let field = try XCTUnwrap(overlay.field)
        func cell(_ x: Int, _ y: Int, _ z: Int) -> UInt8 {
            let x = x - overlay.origin.x
            let y = y - overlay.origin.y
            let z = z - overlay.origin.z
            return field.cells[x + z * field.size.x + y * field.size.x * field.size.z]
        }
        XCTAssertEqual(cell(4, 2, 4) & 17, 1)
        XCTAssertEqual(cell(1, 2, 4) & 17, 17)
        XCTAssertEqual(source.state(.init(x: 4, y: 2, z: 4)), .air)
        XCTAssertTrue(field.cells.contains { $0 & 2 != 0 })
        XCTAssertTrue(field.cells.contains { $0 & 4 != 0 })
    }

    func testCapturedTerrainAndGrassStayVisibleWithoutBecomingEnvelopeFog() throws {
        let building = courtyard()
        let size = SIMD3(17, 6, 17)
        var cells = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for z in 0..<size.z {
            for x in 0..<size.x { cells[x + z * size.x] = 2 }
        }
        for index in building.indices.indices {
            let x = index % building.size.x + 4
            let z = index / building.size.x % building.size.z + 4
            let y = index / (building.size.x * building.size.z)
            cells[x + z * size.x + y * size.x * size.z] = building.indices[index]
        }
        cells[1 + size.x + size.x * size.z] = 3
        let source = BlockClipboard(
            dataVersion: 3955, size: size,
            palette: building.palette + [.init(name: "minecraft:grass_block", properties: [:]), .init(name: "minecraft:short_grass", properties: [:])],
            indices: cells, objects: [])
        let origin = BlockPosition(x: 100, y: 64, z: -40)
        let sheet = try SelectionProjections.render(source, origin: origin, materials: nil, coloring: .blocks, layers: [.envelope], scope: .structure)
        let overlay = try XCTUnwrap(sheet.volumeOverlay)
        let field = try XCTUnwrap(overlay.field)
        func cell(_ point: SIMD3<Int>) -> UInt8 {
            let local = origin + point - overlay.origin
            return field.cells[local.x + local.z * field.size.x + local.y * field.size.x * field.size.z]
        }
        XCTAssertEqual(sheet.views.count, 6)
        XCTAssertEqual(cell(SIMD3(8, 2, 8)) & 17, 1)
        XCTAssertEqual(cell(SIMD3(5, 2, 8)) & 17, 17)
        XCTAssertEqual(cell(SIMD3(1, 0, 1)) & 17, 16)
        XCTAssertEqual(cell(SIMD3(1, 1, 1)) & 17, 16)
        XCTAssertEqual(source.indices, cells)
    }

    func testThinStructuresKeepTheFogTraversalBudgetAfterEnvelopeInference() throws {
        let source = BlockClipboard(
            dataVersion: 3955, size: SIMD3(1, 1, 470), palette: [.init(name: "minecraft:stone", properties: [:])],
            indices: [UInt32](repeating: 0, count: 470), objects: [])
        let sheet = try SelectionProjections.render(source, origin: .zero, materials: nil, coloring: .blocks, layers: [.envelope], scope: .structure)
        let overlay = try XCTUnwrap(sheet.volumeOverlay)
        let field = try XCTUnwrap(overlay.field)
        XCTAssertLessThanOrEqual(field.size.x + field.size.y + field.size.z, VolumeOverlay.traversalLimit)
        XCTAssertEqual(sheet.views.count, 6)
        XCTAssertTrue(field.cells.contains { $0 & 17 == 17 })
    }

    func testLayerSwitchesAndSectionReuseMasksAndPreserveTheSixWholeViews() async throws {
        let source = courtyard()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/volume-study")) { _ in nil }
        let session = ProjectionSession(document: document, scope: .structure)
        session.mode = .sides
        session.layers = [.envelope]
        session.showVirtual(source)
        await session.waitUntilIdle()
        XCTAssertNil(session.failure, session.status)
        let identity = try XCTUnwrap(session.volumeOverlay?.field?.id)
        let originalOverlay = try XCTUnwrap(session.volumeOverlay?.id)
        for layer: ProjectionLayers in [.aura, .cavern, [.envelope, .aura, .cavern, .ground]] {
            session.layers = layer
            await session.waitUntilIdle()
            XCTAssertNil(session.failure, session.status)
            XCTAssertEqual(session.volumeOverlay?.field?.id, identity)
        }
        let combinedOverlay = try XCTUnwrap(session.volumeOverlay?.id)
        session.layers = [.envelope]
        XCTAssertFalse(session.running)
        XCTAssertEqual(session.volumeOverlay?.id, originalOverlay)
        session.layers = [.envelope, .aura, .cavern, .ground]
        XCTAssertFalse(session.running)
        XCTAssertEqual(session.volumeOverlay?.id, combinedOverlay)
        let before = try XCTUnwrap(session.sheet).views.map(\.pixels)
        session.section = .init(axis: 1, position: 3)
        await session.waitUntilIdle()
        XCTAssertNil(session.failure, session.status)
        XCTAssertEqual(session.volumeOverlay?.field?.id, identity)
        XCTAssertEqual(session.sheet?.views.map(\.pixels), before)
        let overlay = try XCTUnwrap(session.volumeOverlay)
        XCTAssertTrue(overlay.parts.filter { $0.kind != 8 }.flatMap(\.points).allSatisfy { $0.y <= Float(3 - overlay.origin.y) })
        XCTAssertLessThanOrEqual(session.cachedSheetBytes, 32 << 20)
        XCTAssertEqual(source.indices, courtyard().indices)
        session.update(nil)
        XCTAssertNil(session.volumeOverlay)
        XCTAssertNil(session.sheet)
    }

    func testFogIsReadyEvenWhenSixSidesCannotLoadEntityTextures() async throws {
        let source = courtyard()
        let value = BlockClipboard(
            dataVersion: source.dataVersion, size: source.size, palette: source.palette, indices: source.indices, objects: source.objects,
            entities: [
                .compound([
                    "id": .string("minecraft:pig"), "UUID": .ints([1, 2, 3, 4]),
                    "Pos": .list(type: 6, [.double(4.5), .double(1), .double(4.5)]),
                ])
            ])
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/volume-before-images")) { _ in nil }
        let session = ProjectionSession(document: document, settings: PreviewSettings(coloring: .blocks), scope: .structure)
        session.mode = .sides
        session.layers = [.envelope]
        session.showVirtual(value)
        await session.waitUntilIdle()
        XCTAssertEqual(session.failure, "Entity textures are still loading")
        XCTAssertNil(session.sheet)
        let overlay = try XCTUnwrap(session.volumeOverlay)
        XCTAssertNotNil(overlay.field)
        XCTAssertEqual(overlay.parts.map(\.kind), [1])
        session.coloring = .families
        XCTAssertEqual(session.volumeOverlay?.id, overlay.id)
        await session.waitUntilIdle()
        XCTAssertEqual(session.volumeOverlay?.id, overlay.id)
        session.layers = []
        XCTAssertNil(session.volumeOverlay)
        await session.waitUntilIdle()
        session.layers = [.aura]
        await session.waitUntilIdle()
        XCTAssertEqual(session.volumeOverlay?.field?.id, overlay.field?.id)
        XCTAssertEqual(session.volumeOverlay?.parts.map(\.kind), [2])
        session.showVirtual(source, at: .init(x: 16, y: 32, z: -16))
        XCTAssertNil(session.volumeOverlay)
        await session.waitUntilIdle()
        XCTAssertNil(session.failure, session.status)
        XCTAssertEqual(session.images.count, 6)
        XCTAssertNotEqual(session.volumeOverlay?.field?.id, overlay.field?.id)
        session.update(nil)
        XCTAssertNil(session.volumeOverlay)
    }

    func testDensityAndColoringKeepThePreparedVolumeIdentity() async throws {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/volume-settings")) { _ in nil }
        let session = ProjectionSession(document: document, settings: PreviewSettings(coloring: .blocks), scope: .structure)
        session.mode = .sides
        session.layers = [.envelope]
        session.showVirtual(courtyard())
        await session.waitUntilIdle()
        let overlay = try XCTUnwrap(session.volumeOverlay)
        let sheet = try XCTUnwrap(session.sheet)
        for density in [0, VolumeOverlay.defaultDensity, VolumeOverlay.densityRange.upperBound] {
            session.volumeDensity = density
            XCTAssertFalse(session.running)
            XCTAssertEqual(session.volumeOverlay?.id, overlay.id)
            XCTAssertEqual(session.sheet?.id, sheet.id)
        }
        session.coloring = .families
        XCTAssertEqual(session.volumeOverlay?.id, overlay.id)
        await session.waitUntilIdle()
        XCTAssertNil(session.failure, session.status)
        XCTAssertEqual(session.volumeOverlay?.id, overlay.id)
        XCTAssertNotEqual(session.sheet?.id, sheet.id)
    }

    func testInvalidClipboardCannotPublishAPartialVolume() async throws {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/invalid-volume")) { _ in nil }
        let session = ProjectionSession(document: document, scope: .structure)
        session.mode = .sides
        session.layers = [.ground]
        session.showVirtual(
            BlockClipboard(
                dataVersion: 3955, size: SIMD3(2, 1, 2), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: []))
        await session.waitUntilIdle()
        XCTAssertEqual(session.failure, "Invalid or oversized block clipboard")
        XCTAssertNil(session.volumeOverlay)
        XCTAssertNil(session.sheet)
    }

    func testFreshCaptureCannotReuseMasksFromAnOlderDocumentView() async throws {
        let source = DocumentSource(
            column: ChunkColumn(
                address: .init(x: 0, z: 0), dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [.init(name: "minecraft:stone", properties: [:])], indices: .init(repeating: 0, count: 4096))],
                sourceBytes: 0, fingerprint: 0),
            digest: Data([1]))
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/fresh-volume")) { _ in source }
        let session = ProjectionSession(document: document, settings: PreviewSettings(coloring: .blocks), scope: .structure)
        session.mode = .sides
        session.layers = [.envelope]
        session.documentChanged(await document.snapshot())
        session.update(.init(selection: .init(.zero, .init(x: 8, y: 5, z: 8))))
        session.shown = true
        await session.waitUntilIdle()
        let before = try XCTUnwrap(session.volumeOverlay)
        let point = BlockPosition(x: 4, y: 2, z: 4)
        func occupied(_ overlay: VolumeOverlay) throws -> Bool {
            let field = try XCTUnwrap(overlay.field)
            let p = SIMD3(point.x - overlay.origin.x, point.y - overlay.origin.y, point.z - overlay.origin.z)
            return field.cells[p.x + p.z * field.size.x + p.y * field.size.x * field.size.z] & 16 != 0
        }
        XCTAssertTrue(try occupied(before))
        _ = try await document.fill(.init(point, point), with: .air, id: UUID())
        session.coloring = .families
        await session.waitUntilIdle()
        session.documentChanged(await document.snapshot())
        await session.waitUntilIdle()
        XCTAssertNil(session.failure, session.status)
        let after = try XCTUnwrap(session.volumeOverlay)
        XCTAssertNotEqual(after.field?.id, before.field?.id)
        XCTAssertFalse(try occupied(after))
        XCTAssertTrue(try occupied(before))
    }

    func testGroundReferenceDoesNotGrowWhenOuterLayersAreShown() throws {
        func ground(_ layers: ProjectionLayers) throws -> [SIMD3<Float>] {
            let sheet = try SelectionProjections.render(
                courtyard(), origin: .init(x: 30, y: 60, z: -10), materials: nil, coloring: .blocks, layers: layers, scope: .structure)
            let overlay = try XCTUnwrap(sheet.volumeOverlay)
            let part = try XCTUnwrap(overlay.parts.first { $0.kind == 8 })
            return part.points.map { SIMD3($0.x, $0.y, $0.z) + SIMD3<Float>(overlay.origin.vector) }
        }
        XCTAssertEqual(try ground([.ground]), try ground([.envelope, .aura, .cavern, .ground]))
    }

    private func courtyard() -> BlockClipboard {
        let size = SIMD3(9, 6, 9)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for y in 0..<5 {
            for z in 1...7 {
                for x in 1...7 where y == 0 || x == 1 || x == 7 || z == 1 || z == 7 {
                    indices[x + z * size.x + y * size.x * size.z] = 1
                }
            }
        }
        return BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: indices, objects: [])
    }
}
