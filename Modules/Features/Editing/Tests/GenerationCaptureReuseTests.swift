import Document
import Editing
import Formats
import Foundation
import Meshing
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@MainActor final class GenerationCaptureReuseTests: XCTestCase {
    func testDomeNearTheCoordinateLimitUsesTheStructureContext() async throws {
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [try BlockCatalog.resolve("stone")], indices: [0], objects: [])
        let origin = BlockPosition(x: 0, y: 2030, z: 0)
        guard case .compound(var root) = try StructureFormat.root(value, spongeVersion: nil) else { return XCTFail("Missing structure root") }
        root["StructuraOrigin"] = .ints([0, 2030, 0])
        let file = URL(fileURLWithPath: "/in-memory/high-generation.nbt")
        let source = try StructureSource(file: file, data: StructureFormat.encodedRoot(.compound(root), format: .nbt))
        let (editing, _) = generationEditor(source)
        await editing.refreshStatus()
        editing.select(BlockSelection(origin, origin))
        await editing.waitForSelection()
        editing.generateStructure(.dome)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.statusModel.message)
        editing.apply()
        await editing.waitForAction()
        let bounds = try XCTUnwrap(editing.documentBounds)
        XCTAssertGreaterThan(bounds.volume, 1)
        XCTAssertTrue(bounds.contains(origin))
        XCTAssertNoThrow(try bounds.validateRange())
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds, source.bounds)
        await editing.finish()
    }

    func testOversizedGenerationDoesNotCaptureAndReducingDepthPreviewsTheSameSelection() async throws {
        let size = SIMD3(128, 32, 128)
        let support = BlockPosition(x: 64, y: 8, z: 64)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        indices[try XCTUnwrap(BlockVolumeIndex.index(support, size: size))] = 1
        let value = BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, try BlockCatalog.resolve("stone")], indices: indices, objects: [])
        let (editing, reader) = try generationEditor(value)
        await editing.refreshStatus()
        let bounds = value.selection(at: .zero)
        editing.select(bounds)
        await editing.waitForSelection()
        await editing.rotationWork.wait()
        await editing.projections.waitUntilIdle()
        await reader.reset()

        editing.generateStructure(.ground)
        await editing.waitForAction()
        let refusedReads = await reader.reads
        XCTAssertEqual(refusedReads, 0)
        XCTAssertTrue(editing.statusModel.message.contains("2,097,152"), editing.statusModel.message)
        XCTAssertFalse(editing.hasGenerationPreview)
        XCTAssertFalse(editing.preparingGeneration)
        XCTAssertFalse(editing.busy)

        editing.generationModel.profile.depth = 4
        editing.generateStructure(.ground)
        await editing.waitForAction()
        await editing.previewWork.wait()
        let resumedReads = await reader.reads
        XCTAssertGreaterThan(resumedReads, 0)
        XCTAssertEqual(editing.selectionRequest?.selection, bounds)
        XCTAssertTrue(editing.canApplyPreview, editing.statusModel.message)
        await editing.finish()
    }

    func testIsolatedGenerationRejectsOmissionsInsideTheRoomAndGrowsThroughKnownAir() async throws {
        for generator in StructureGenerator.allCases {
            let fixture = try SparseGenerationFixture(generator)
            for omitted in [true, false] {
                let value = try fixture.value(omittingTarget: omitted)
                let editing = try await generationRoom(fixture, value: value)
                let document = editing.document
                editing.generateStructure(generator)
                await editing.waitForAction()
                await editing.previewWork.wait()
                if omitted {
                    XCTAssertFalse(editing.hasGenerationPreview, generator.rawValue)
                    XCTAssertTrue(editing.statusModel.message.contains("unknown surroundings"), editing.statusModel.message)
                    let stored = try await document.readSelection(fixture.bounds)
                    XCTAssertNil(stored.state(fixture.target))
                } else {
                    XCTAssertTrue(editing.canApplyPreview, editing.statusModel.message)
                    editing.apply()
                    await editing.waitForAction()
                    let grown = await document.bounds
                    XCTAssertNotEqual(grown, fixture.bounds)
                    let stored = try await document.readSelection(BlockSelection(fixture.target, fixture.target))
                    XCTAssertEqual(stored.state(.zero), fixture.material)
                    editing.undo()
                    await editing.waitForAction()
                }
                let restored = try await document.readSelection(fixture.bounds)
                let bounds = await document.bounds
                let status = await document.status()
                XCTAssertTrue(restored.hasSameBlocks(as: value))
                XCTAssertEqual(bounds, fixture.bounds)
                XCTAssertFalse(status.isDirty)
                await editing.finish()
            }
        }
    }

    func testGroundAndDomeRejectAStoredPassengerAtTheSurfaceAndPreserveTheNearbyTree() async throws {
        for generator in StructureGenerator.allCases {
            let fixture = try SparseGenerationFixture(generator)
            for intersects in [true, false] {
                let root = fixture.bounds.upper
                let rider = intersects ? fixture.target : root + SIMD3(0, 0, -1)
                var value = try fixture.value(omittingTarget: false)
                value.entities = [vehicle(at: root, passengerAt: rider)]
                let editing = try await generationRoom(fixture, value: value)
                editing.generateStructure(generator)
                await editing.waitForAction()
                await editing.previewWork.wait()
                if intersects {
                    XCTAssertFalse(editing.hasGenerationPreview, generator.rawValue)
                    XCTAssertTrue(editing.statusModel.message.contains("intersects an object with data"), editing.statusModel.message)
                } else {
                    XCTAssertTrue(editing.canApplyPreview, editing.statusModel.message)
                    editing.apply()
                    await editing.waitForAction()
                }
                let status = await editing.document.status()
                let restored = try await editing.document.readSelection(fixture.bounds)
                XCTAssertEqual(restored.entities, value.entities)
                XCTAssertEqual(restored.state(fixture.target), intersects ? .air : fixture.material)
                XCTAssertEqual(status.isDirty, !intersects)
                await editing.finish()
            }
        }
    }

    func testPassengerOfSelectedRootAlsoProtectsItsPositionOutsideTheSelection() throws {
        for generator in StructureGenerator.allCases {
            let fixture = try SparseGenerationFixture(generator)
            var source = fixture.source
            source.entities = [vehicle(at: .zero, passengerAt: fixture.target - fixture.selection.lower)]
            let layout = try StructureGeneration.prepare(source, profile: fixture.profile.applicable(to: generator))
            XCTAssertThrowsError(try layout.build(generator, seed: fixture.seed)) {
                XCTAssertTrue($0.localizedDescription.contains("intersects an object with data"), $0.localizedDescription)
            }
        }
    }

    private func generationRoom(_ fixture: SparseGenerationFixture, value: BlockClipboard) async throws -> EditingSession {
        let (editing, _) = try generationEditor(value)
        await editing.refreshStatus()
        editing.select(fixture.selection)
        await editing.waitForSelection()
        editing.generationModel.profile = fixture.profile
        editing.generationModel.domeTerrainReach = fixture.profile.depth
        editing.generationModel.seed = fixture.seed
        return editing
    }

    private func generationEditor(_ value: BlockClipboard) throws -> (EditingSession, GenerationCaptureReader) {
        let source = try StructureSource(value: value, file: URL(fileURLWithPath: "/in-memory/sparse-generation.nbt"))
        return generationEditor(source)
    }

    private func generationEditor(_ source: StructureSource) -> (EditingSession, GenerationCaptureReader) {
        let reader = GenerationCaptureReader(source.columns)
        let document = WorldDocument(world: source.file, bounds: source.bounds, context: DocumentPersistence.structure(source)) {
            await reader.read($0)
        }
        let editing = EditingSession(
            document: document, structure: source, showPreview: { $0.map { PreparedPreview(origin: $0.origin) } }, changed: { _ in })
        return (editing, reader)
    }

    private func vehicle(at point: BlockPosition, passengerAt rider: BlockPosition) -> NBT {
        func position(_ p: BlockPosition) -> NBT {
            .list(type: 6, [.double(Double(p.x) + 0.25), .double(Double(p.y) + 0.5), .double(Double(p.z) + 0.75)])
        }
        return .compound([
            "id": .string("minecraft:boat"), "UUID": .ints([0, 0, 0, 1]), "Pos": position(point),
            "Passengers": .list(
                type: 10,
                [
                    .compound([
                        "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, 2]), "Pos": position(rider),
                        "Foreign": .compound(["Long": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []), "Short": .short(7)]),
                    ])
                ]),
        ])
    }

    func testWholeCaptureAvoidsOneReadWhileDifferentRequestsKeepFullContextAndExactData() async throws {
        var counts: [String: Int] = [:]
        var whole: BlockClipboard?
        for kind in ["whole", "thickness", "partial", "cells", "shape"] {
            let fixture = try await GenerationCaptureFixture.make(kind: kind)
            let editing = fixture.editing
            defer { Task { await editing.finish() } }
            await fixture.reader.reset()
            editing.generateStructure(.ground)
            await editing.waitForAction()
            await editing.previewWork.wait()
            counts[kind] = await fixture.reader.reads
            XCTAssertTrue(editing.hasGenerationPreview, kind + ": " + editing.statusModel.message)
            XCTAssertTrue(editing.canApplyPreview, kind + ": " + editing.previewDetail)
            let actual = try XCTUnwrap(try editing.preview?.validatedEdits().first)
            let expected = try fixture.reference()
            XCTAssertEqual(actual.selection, expected.selection, kind)
            let value = try XCTUnwrap(actual.clipboard)
            let reference = try XCTUnwrap(expected.clipboard)
            XCTAssertTrue(value.hasSameBlocks(as: reference), kind)
            XCTAssertEqual(value.objects, reference.objects, kind)
            if kind == "whole" { whole = value }
            if kind == "thickness" { XCTAssertTrue(value.hasSameBlocks(as: try XCTUnwrap(whole))) }
            print("GENERATION_CAPTURE_REQUEST kind=" + kind + " reads=" + String(counts[kind]!))
            await editing.finish()
        }
        XCTAssertEqual(try XCTUnwrap(counts["thickness"]), try XCTUnwrap(counts["whole"]) + 1)
    }

    func testMatchingCaptureKeepsTypedNBTAndOneApplyUndoWithOriginalBounds() async throws {
        let fixture = try await GenerationCaptureFixture.make(kind: "whole")
        let editing = fixture.editing
        defer { Task { await editing.finish() } }
        editing.generateStructure(.ground)
        await editing.waitForAction()
        await editing.previewWork.wait()
        let command = try XCTUnwrap(editing.presentedPreview?.edit?.identifier, editing.statusModel.message)
        editing.apply()
        await editing.waitForAction()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.entries.first?.commandID, command)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(column?.blockEntities.first { $0.position == .init(x: 2, y: 1, z: 2) }?.data["Foreign"], fixture.foreign)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.readSelection(fixture.bounds)
        let status = await editing.document.status()
        let bounds = await editing.document.bounds
        XCTAssertTrue(restored.hasSameBlocks(as: fixture.value))
        XCTAssertEqual(restored.objects.first?.data["Foreign"], fixture.foreign)
        XCTAssertEqual(bounds, fixture.bounds)
        XCTAssertFalse(status.isDirty)
        await editing.finish()
    }

    func testChangedSeedProfileOrTargetCannotApplyTheReusedGeneration() async throws {
        for change in 0..<3 {
            let fixture = try await GenerationCaptureFixture.make(kind: "whole")
            let editing = fixture.editing
            defer { Task { await editing.finish() } }
            editing.generateStructure(.ground)
            await editing.waitForAction()
            await editing.previewWork.wait()
            XCTAssertTrue(editing.canApplyPreview, editing.statusModel.message)
            switch change {
            case 0: editing.generationModel.seed += 1
            case 1: editing.generationModel.profile.depth += 1
            default: editing.select(BlockSelection(.zero, .init(x: 6, y: 5, z: 7)))
            }
            XCTAssertFalse(editing.canApplyPreview)
            editing.apply()
            await editing.waitForAction()
            let history = await editing.document.history()
            let status = await editing.document.status()
            XCTAssertTrue(history.entries.isEmpty)
            XCTAssertFalse(status.isDirty)
            await editing.finish()
        }
    }
}

@MainActor private struct GenerationCaptureFixture {
    let editing: EditingSession
    let reader: GenerationCaptureReader
    let value: BlockClipboard
    let columns: [ColumnAddress: ChunkColumn]
    let foreign: NBT
    var bounds: BlockSelection { value.selection(at: .zero) }

    static func make(kind: String) async throws -> Self {
        let size = SIMD3(8, 6, 8)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for y in 0..<size.y {
            for z in 0..<size.z {
                for x in 0..<size.x where x == 0 || x == 7 || y == 0 || y == 5 || z == 0 || z == 7 {
                    indices[x + z * size.x + y * size.x * size.z] = 1
                }
            }
        }
        indices[2 + 2 * size.x + size.x * size.z] = 2
        let foreign = NBT.compound(["Long": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []), "Short": .short(7)])
        let value = BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, try BlockCatalog.resolve("stone"), try BlockCatalog.resolve("barrel")], indices: indices,
            objects: [.init(position: .init(x: 2, y: 1, z: 2), data: .compound(["id": .string("minecraft:barrel"), "Foreign": foreign]))])
        let source = try StructureSource(value: value, file: URL(fileURLWithPath: "/in-memory/generation-capture.nbt"))
        let reader = GenerationCaptureReader(source.columns)
        let document = WorldDocument(world: source.file, bounds: source.bounds, context: DocumentPersistence.structure(source)) { await reader.read($0) }
        let editing = EditingSession(document: document, structure: source, showPreview: { $0.map { PreparedPreview(origin: $0.origin) } }, changed: { _ in })
        editing.setApplyImmediately(false)
        await editing.refreshStatus()
        editing.select(kind == "partial" ? BlockSelection(.init(x: 2, y: 1, z: 2), .init(x: 5, y: 4, z: 5)) : source.bounds)
        switch kind {
        case "cells":
            editing.selectionModel.selected.cells = Set(
                (0..<size.y).flatMap { y in
                    (0..<size.z).flatMap { z in (0..<4).map { x in BlockPosition(x: x, y: y, z: z) } }
                })
        case "shape": editing.selectionModel.shape = .ellipsoid
        case "thickness": editing.selectionModel.thickness = 2
        default: break
        }
        await editing.waitForSelection()
        return Self(editing: editing, reader: reader, value: source.clipboard, columns: source.columns, foreign: foreign)
    }

    func reference() throws -> RegionEdit {
        let request = try XCTUnwrap(editing.selectionRequest)
        let raw = try ClipboardCapture.read(request.selection, columns: columns)
        let source = try raw.filtered(in: request.selection, shape: request.shape, cells: request.cells, thickness: request.thickness)
        let layout = try StructureGeneration.prepare(source, profile: editing.generationModel.profile.applicable(to: .ground))
        let region = BlockSelection(request.selection.lower + layout.bounds.lower, request.selection.lower + layout.bounds.upper)
        let contextRegion = BlockSelection(
            .init(x: max(region.lower.x, bounds.lower.x), y: max(region.lower.y, bounds.lower.y), z: max(region.lower.z, bounds.lower.z)),
            .init(x: min(region.upper.x, bounds.upper.x), y: min(region.upper.y, bounds.upper.y), z: min(region.upper.z, bounds.upper.z)))
        let context = try ClipboardCapture.read(contextRegion, columns: columns)
        let environment = try layout.environment(containing: context, at: contextRegion.lower - region.lower, exteriorIsAir: true)
        return try layout.build(.ground, seed: editing.generationModel.seed, environment: environment).edit(at: request.selection.lower)
    }
}

private actor GenerationCaptureReader {
    private let columns: [ColumnAddress: ChunkColumn]
    private(set) var reads = 0

    init(_ columns: [ColumnAddress: ChunkColumn]) { self.columns = columns }
    func reset() { reads = 0 }

    func read(_ address: ColumnAddress) -> DocumentSource? {
        reads += 1
        return columns[address].map { DocumentSource(column: $0, digest: Data([1])) }
    }
}
