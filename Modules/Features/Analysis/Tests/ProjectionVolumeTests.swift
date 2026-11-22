import Document
import Formats
import Meshing
import WorldModel
import XCTest

@testable import Analysis

@MainActor final class ProjectionVolumeTests: XCTestCase {
    func testProtectedAirAndBuildingBlocksShareTheMeshAtTheExactCutawayBoundary() throws {
        let source = courtyard()
        let sheet = try SelectionProjections.render(
            source, origin: .zero, materials: nil, coloring: .blocks, layers: [.envelope], scope: .structure,
            section: .init(axis: 1, position: 3))
        let overlay = try XCTUnwrap(sheet.volumeOverlay)
        let data = try XCTUnwrap(sheet.volumeData)
        XCTAssertTrue(try protected(SIMD3(4, 2, 4), in: data))
        XCTAssertTrue(try protected(SIMD3(1, 2, 4), in: data))
        XCTAssertEqual(source.state(.init(x: 4, y: 2, z: 4)), .air)
        let points = try XCTUnwrap(overlay.parts.first).points
        XCTAssertTrue(
            stride(from: 0, to: points.count, by: 6).contains { start in
                let face = points[start..<(start + 6)]
                guard let x0 = face.map(\.x).min(), let x1 = face.map(\.x).max(), let z0 = face.map(\.z).min(), let z1 = face.map(\.z).max() else {
                    return false
                }
                return face.allSatisfy { $0.w == 3 && $0.y + Float(overlay.origin.y) == 3 }
                    && x0 + Float(overlay.origin.x) <= 4 && x1 + Float(overlay.origin.x) >= 5
                    && z0 + Float(overlay.origin.z) <= 4 && z1 + Float(overlay.origin.z) >= 5
            })
        XCTAssertTrue(try XCTUnwrap(data.envelope).aura.contains(true))
        XCTAssertTrue(try XCTUnwrap(data.envelope).cavern.contains(true))
    }

    func testCapturedTerrainAndGrassStayVisibleOutsideTheEnvelopeMesh() throws {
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
        let data = try XCTUnwrap(sheet.volumeData)
        XCTAssertEqual(sheet.views.count, 6)
        XCTAssertTrue(try protected(SIMD3(8, 2, 8), in: data, origin: origin))
        XCTAssertTrue(try protected(SIMD3(5, 2, 8), in: data, origin: origin))
        XCTAssertFalse(try protected(SIMD3(1, 0, 1), in: data, origin: origin))
        XCTAssertFalse(try protected(SIMD3(1, 1, 1), in: data, origin: origin))
        XCTAssertFalse(try XCTUnwrap(source.state(.init(x: 1, y: 0, z: 1))).isAir)
        XCTAssertFalse(try XCTUnwrap(source.state(.init(x: 1, y: 1, z: 1))).isAir)
        XCTAssertEqual(source.indices, cells)
    }

    func testLongStructuresUseTheMeshBudgetWithoutAFogTraversalLimit() throws {
        let source = BlockClipboard(
            dataVersion: 3955, size: SIMD3(1, 1, 1100), palette: [.init(name: "minecraft:stone", properties: [:])],
            indices: [UInt32](repeating: 0, count: 1100), objects: [])
        let sheet = try SelectionProjections.render(source, origin: .zero, materials: nil, coloring: .blocks, layers: [.envelope], scope: .structure)
        let overlay = try XCTUnwrap(sheet.volumeOverlay)
        XCTAssertFalse(overlay.parts.isEmpty)
        XCTAssertLessThanOrEqual(overlay.parts.reduce(0) { $0 + $1.points.count }, VolumeOverlay.pointLimit)
        XCTAssertEqual(sheet.views.count, 6)
        XCTAssertTrue(try protected(SIMD3(0, 0, 1099), in: XCTUnwrap(sheet.volumeData)))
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
        let mask = try XCTUnwrap(session.sheet?.volumeData?.envelope).envelope
        let originalOverlay = try XCTUnwrap(session.volumeOverlay?.id)
        for layer: ProjectionLayers in [.aura, .cavern, [.envelope, .aura, .cavern, .ground]] {
            session.layers = layer
            await session.waitUntilIdle()
            XCTAssertNil(session.failure, session.status)
            XCTAssertEqual(session.sheet?.volumeData?.envelope?.envelope, mask)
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
        XCTAssertEqual(session.sheet?.volumeData?.envelope?.envelope, mask)
        XCTAssertEqual(session.sheet?.views.map(\.pixels), before)
        let overlay = try XCTUnwrap(session.volumeOverlay)
        XCTAssertTrue(overlay.parts.filter { $0.kind != 8 }.flatMap(\.points).allSatisfy { $0.y <= Float(3 - overlay.origin.y) })
        XCTAssertLessThanOrEqual(session.cachedSheetBytes, 32 << 20)
        XCTAssertEqual(source.indices, courtyard().indices)
        session.update(nil)
        XCTAssertNil(session.volumeOverlay)
        XCTAssertNil(session.sheet)
    }

    func testMeshIsReadyEvenWhenSixSidesCannotLoadEntityTextures() async throws {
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
        XCTAssertFalse(overlay.parts.flatMap(\.points).isEmpty)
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
        XCTAssertNotEqual(session.volumeOverlay?.id, overlay.id)
        XCTAssertEqual(session.volumeOverlay?.parts.map(\.kind), [2])
        session.showVirtual(source, at: .init(x: 16, y: 32, z: -16))
        XCTAssertNil(session.volumeOverlay)
        await session.waitUntilIdle()
        XCTAssertNil(session.failure, session.status)
        XCTAssertEqual(session.images.count, 6)
        XCTAssertNotEqual(session.volumeOverlay?.origin, overlay.origin)
        session.update(nil)
        XCTAssertNil(session.volumeOverlay)
    }

    func testContoursAndColoringKeepThePreparedVolumeIdentity() async throws {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/volume-settings")) { _ in nil }
        let session = ProjectionSession(document: document, settings: PreviewSettings(coloring: .blocks), scope: .structure)
        session.mode = .sides
        session.layers = [.envelope]
        session.showVirtual(courtyard())
        await session.waitUntilIdle()
        let overlay = try XCTUnwrap(session.volumeOverlay)
        let sheet = try XCTUnwrap(session.sheet)
        for contours in [true, false] {
            session.volumeContours = contours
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
        func leftEdge(_ overlay: VolumeOverlay) throws -> Float {
            try XCTUnwrap(overlay.parts.flatMap(\.points).map(\.x).min()) + Float(overlay.origin.x)
        }
        XCTAssertEqual(try leftEdge(before), 0)
        _ = try await document.fill(.init(.zero, .init(x: 0, y: 5, z: 8)), with: .air, id: UUID())
        session.coloring = .families
        await session.waitUntilIdle()
        session.documentChanged(await document.snapshot())
        await session.waitUntilIdle()
        XCTAssertNil(session.failure, session.status)
        let after = try XCTUnwrap(session.volumeOverlay)
        XCTAssertNotEqual(after.id, before.id)
        XCTAssertEqual(try leftEdge(after), 1)
        XCTAssertEqual(try leftEdge(before), 0)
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

    private func protected(_ point: SIMD3<Int>, in data: ProjectionVolumeData, origin: BlockPosition = .zero) throws -> Bool {
        let mask = try XCTUnwrap(data.envelope)
        let local = origin + point - data.origin
        return mask.envelope[local.x + local.z * mask.size.x + local.y * mask.size.x * mask.size.z]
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
