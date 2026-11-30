import Assets
import Document
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Analysis

@MainActor final class ProjectionVolumeTests: XCTestCase {
    func testProtectedAirAndBuildingBlocksShareTheEnvelope() throws {
        let source = courtyard()
        let sheet = try SelectionProjections.render(
            source, origin: .zero, materials: nil, coloring: .blocks, layers: [.envelope], scope: .structure)
        let overlay = try XCTUnwrap(sheet.volumeOverlay)
        XCTAssertTrue(overlay.parts.contains { !$0.points.isEmpty })
        XCTAssertEqual(sheet.views.count, 6)
        let data = try XCTUnwrap(sheet.volumeData)
        XCTAssertTrue(try protected(SIMD3(4, 2, 4), in: data))
        XCTAssertTrue(try protected(SIMD3(1, 2, 4), in: data))
        XCTAssertEqual(source.state(.init(x: 4, y: 2, z: 4)), .air)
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

    func testOpenBeachNotchKeepsBothShoreSectionsInTheIsolateVolumes() async throws {
        let size = SIMD3(17, 8, 8)
        let sand = BlockState(name: "minecraft:sand", properties: [:])
        let water = BlockState(name: "minecraft:water", properties: ["level": "0"])
        let notch = SIMD3(3, 1, 4)
        let nearShore = SIMD3(2, 1, 4)
        let farShore = SIMD3(16, 0, 3)
        let farWater = SIMD3(16, 2, 3)
        let farCavern = SIMD3(18, 1, 3)
        func index(_ p: SIMD3<Int>, in size: SIMD3<Int>) -> Int { p.x + p.z * size.x + p.y * size.x * size.z }
        var cells = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for y in 0...2 {
            for z in 1...6 {
                for x in 0...5 where x != 3 || z < 3 { cells[index(SIMD3(x, y, z), in: size)] = 1 }
                for x in 13...16 { cells[index(SIMD3(x, y, z), in: size)] = y == 0 ? 1 : 2 }
            }
        }
        let turtles: [NBT] = [1.5, 16.5].enumerated().map { offset, x in
            .compound([
                "id": .string("minecraft:turtle"), "UUID": .ints([0, 0, 0, Int32(offset + 1)]),
                "Pos": .list(type: 6, [.double(x), .double(3), .double(3.5)]),
            ])
        }
        let source = BlockClipboard(dataVersion: 3955, size: size, palette: [.air, sand, water], indices: cells, objects: [], entities: turtles)
        let worldOrigin = BlockPosition(x: -31, y: 62, z: -19)
        let columns = try ClipboardColumns.build(source, at: worldOrigin)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/beach-projection")) { address in
            columns[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let captured = try await document.readSelection(SelectionRequest(selection: source.selection(at: worldOrigin)))
        let room = captured.value
        XCTAssertTrue(room.hasSameBlocks(as: source))
        XCTAssertEqual(try (room.entities ?? []).map { try EntityTree.position($0).x }.sorted(), [1.5, 16.5])

        let texture = TexturePixels(name: "fixture", rgba: .init(repeating: 255, count: TexturePixels.byteCount))
        let materials = MaterialLibrary(textures: [texture], layers: ["sand": 0, "water_still": 0, "water_flow": 0])
        let cavernOnly = try SelectionProjections.render(room, origin: .zero, materials: materials, coloring: .blocks, layers: [.cavern], scope: .structure)
        let sheet = try SelectionProjections.render(
            room, origin: .zero, materials: materials, coloring: .blocks, layers: [.cavern, .envelope], scope: .structure)
        let volume = try XCTUnwrap(sheet.volumeData)
        let mask = try XCTUnwrap(volume.envelope)
        XCTAssertTrue(try protected(nearShore, in: volume))
        XCTAssertTrue(try protected(farShore, in: volume))
        XCTAssertTrue(try protected(farWater, in: volume))
        XCTAssertFalse(try protected(notch, in: volume))
        XCTAssertTrue(mask.cavern[index(farCavern &+ mask.offset, in: mask.size)])

        let overlay = try XCTUnwrap(sheet.volumeOverlay)
        let envelope = try XCTUnwrap(overlay.parts.first { Int($0.kind) == ProjectionLayers.envelope.rawValue })
        let cavern = try XCTUnwrap(overlay.parts.first { Int($0.kind) == ProjectionLayers.cavern.rawValue })
        XCTAssertEqual(try XCTUnwrap(envelope.points.map(\.x).max()) + Float(overlay.origin.x), 17)
        XCTAssertGreaterThan(try XCTUnwrap(cavern.points.map(\.x).max()) + Float(overlay.origin.x), Float(farCavern.x))
        XCTAssertEqual(sheet.views.count, 6)
        func sample(_ point: SIMD3<Int>, in view: ProjectionView) -> ArraySlice<UInt8> {
            let pixel = view.geometry.coordinate(.zero + point) &* view.pixelsPerBlock
            let start = (pixel.x + pixel.y * view.pixelWidth) * 4
            return view.pixels[start..<(start + 4)]
        }
        for (side, plain) in zip(sheet.views, cavernOnly.views) {
            XCTAssertEqual(side.geometry, plain.geometry)
            XCTAssertNotEqual(sample(nearShore, in: side), sample(nearShore, in: plain))
            XCTAssertNotEqual(sample(farWater, in: side), sample(farWater, in: plain))
        }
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

    func testLayerSwitchesReuseMasksAndPreserveTheSixWholeViews() async throws {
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
        XCTAssertEqual(session.sheet?.views.count, 6)
        XCTAssertEqual(session.images.count, 6)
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

    func testColoringKeepsThePreparedVolumeIdentity() async throws {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/volume-settings")) { _ in nil }
        let session = ProjectionSession(document: document, settings: PreviewSettings(coloring: .blocks), scope: .structure)
        session.mode = .sides
        session.layers = [.envelope]
        session.showVirtual(courtyard())
        await session.waitUntilIdle()
        let overlay = try XCTUnwrap(session.volumeOverlay)
        let sheet = try XCTUnwrap(session.sheet)
        session.coloring = .families
        XCTAssertEqual(session.volumeOverlay?.id, overlay.id)
        await session.waitUntilIdle()
        XCTAssertNil(session.failure, session.status)
        XCTAssertEqual(session.volumeOverlay?.id, overlay.id)
        XCTAssertNotEqual(session.sheet?.id, sheet.id)
    }

    func testIndependentProjectionsKeepTheirOwnColoring() {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/projection-coloring")) { _ in nil }
        let settings = PreviewSettings(shown: false, layers: [], coloring: .blocks)
        let first = ProjectionSession(document: document, settings: settings, scope: .structure)
        let second = ProjectionSession(document: document, settings: settings, scope: .structure)
        first.showVirtual(courtyard(), reveal: false)
        second.showVirtual(courtyard(), reveal: false)
        first.coloring = .families
        XCTAssertEqual(second.coloring, .blocks)
        first.update(nil)
        XCTAssertNotNil(second.requestedBounds)
        XCTAssertFalse(second.running)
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
