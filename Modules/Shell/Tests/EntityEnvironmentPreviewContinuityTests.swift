import Assets
import Document
import Formats
import Foundation
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@MainActor final class EntityEnvironmentPreviewContinuityTests: XCTestCase {
    private enum BedChange { case remove, add, turn }

    func testRemovingBedKeepsTheUnchangedSleepersPoseThroughPreviewApplyAndHistory() async throws {
        try await verify(.remove)
    }

    func testAddingBedKeepsTheUnchangedSleepersPoseThroughPreviewApplyAndHistory() async throws {
        try await verify(.add)
    }

    func testTurningBedKeepsTheUnchangedSleepersPoseThroughPreviewApplyAndHistory() async throws {
        try await verify(.turn)
    }

    private func verify(_ operation: BedChange) async throws {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let point = BlockPosition(x: 8, y: 2, z: 8)
        let beforeBed = bed(at: point, facing: operation == .add ? nil : "north")
        let afterBed = bed(at: point, facing: operation == .remove ? nil : operation == .turn ? "east" : "north")
        var states = beforeBed
        for z in 0..<16 {
            for x in 0..<16 { states[.init(x: x, y: 1, z: z)] = BlockState(name: "minecraft:stone", properties: [:]) }
        }
        var columns = MeshColumnsFixture.columns(states, around: point) { _ in 0 }
        let created = try EntityCreation(identifier: "minecraft:villager").build(at: SIMD3(8.5, 2.6875, 8.5), dataVersion: 3955)
        guard case .compound(var data) = created else { return XCTFail("Invalid villager fixture") }
        data["UUID"] = .ints([0, 0, 0, 1])
        data["SleepingX"] = .int(8)
        data["SleepingY"] = .int(2)
        data["SleepingZ"] = .int(8)
        data["ForeignLong"] = .long(9_007_199_254_740_993)
        data["ForeignEmpty"] = .list(type: 4, [])
        columns[point.column]?.entities = try WorldEntity.read(.list(type: 10, [.compound(data)]), containerColumn: point.column)
        let inputs = columns
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/bed-preview-" + UUID().uuidString)) { address in
            inputs[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let cells = Set(beforeBed.keys).union(afterBed.keys).sorted { ($0.x, $0.y, $0.z) < ($1.x, $1.y, $1.z) }
        let edits = cells.compactMap { cell -> RegionEdit? in
            guard beforeBed[cell] != afterBed[cell] else { return nil }
            return RegionEdit(selection: BlockSelection(cell, cell), state: afterBed[cell] ?? .air)
        }
        let prepared = try await document.prepareEdit(edits, label: "Change bed", context: Set(inputs.keys))
        let before = try XCTUnwrap(prepared.before[point.column])
        let after = try XCTUnwrap(prepared.after[point.column])
        let entity = try XCTUnwrap(before.entities.first)
        XCTAssertTrue(LivingRootPose.asleep(entity))
        XCTAssertEqual(before.entities, after.entities)
        XCTAssertEqual(before.savedLight(x: 8, y: 3, z: 8), 0)
        XCTAssertEqual(after.savedLight(x: 8, y: 3, z: 8), 0)
        for cell in cells { XCTAssertEqual(after.sections[0]?.state(cell.x, cell.y, cell.z) ?? .air, afterBed[cell] ?? .air) }
        let built = try await Task.detached {
            var geometry = try EditPreview.geometry(
                EditPreview.groups(edits), before: prepared.before, after: prepared.after, materials: materials
            ).destinationOnly()
            geometry.remeshColumns = prepared.edit.remeshColumns
            return (
                try Self.packets(prepared.before, materials: materials), try Self.packets(prepared.after, materials: materials), geometry
            )
        }.value
        XCTAssertEqual(built.2.replacedEntities, [try EntityTree.renderKey(entity)])
        let oldPacket = try XCTUnwrap(built.0.first { $0.address == point.column })
        let newPacket = try XCTUnwrap(built.1.first { $0.address == point.column })
        let oldRange = try XCTUnwrap(oldPacket.entityRanges.first).quads
        let newRange = try XCTUnwrap(newPacket.entityRanges.first).quads
        XCTAssertNotEqual(oldPacket.objects[oldRange].flatMap(\.points), newPacket.objects[newRange].flatMap(\.points))
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0, diagnostics: .off)
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0, diagnostics: .off)
        do {
            let retained = Set(inputs.keys)
            _ = await renderer.retain(retained, revision: 1)
            _ = await reference.retain(retained, revision: 1)
            _ = try await renderer.install(built.0, documentRevision: 0)
            _ = try await reference.install(built.1, documentRevision: 0)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = [.renderTarget, .shaderRead]
            let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
            let focus = SIMD3<Double>(8.5, 2.8, 8.5)
            let eye = focus + SIMD3(5, 3, 5)
            let camera = CameraSnapshot(
                position: eye, forward: simd_normalize(SIMD3<Float>(focus - eye)), aspect: 1, inputAt: nil, orthographicSpan: 5)
            var frame = DrawableFrame(texture: target, camera: camera)
            frame.time = 0
            frame.view.savedLighting = false
            frame.view.animatedTextures = false
            frame.view.weatherMode = .clear
            frame.view.clouds = false
            frame.view.distanceFog = false
            let original = try await pixels(renderer, frame)
            let expected = try await pixels(reference, frame)
            XCTAssertGreaterThan(difference(original, expected), 0)
            let preparedPreview = try await renderer.preparePreview(built.2)
            let preview = try XCTUnwrap(preparedPreview)
            var previewFrame = frame
            previewFrame.preview = preview
            let exact = try await pixels(renderer, previewFrame)
            XCTAssertEqual(difference(exact, expected), 0)
            let cancelled = try await pixels(renderer, frame)
            XCTAssertEqual(difference(cancelled, original), 0)
            let applied = try await document.apply(prepared.edit, id: UUID())
            let change = try XCTUnwrap(applied)
            XCTAssertEqual(change.commandID, prepared.edit.identifier)
            await renderer.invalidate(change.affected, documentRevision: change.revision)
            await renderer.commitPreview(preview, revision: change.revision, addresses: change.affected, erasing: operation == .remove)
            let accepted = try await pixels(renderer, frame)
            let bounds = await renderer.pendingPreviewBounds
            XCTAssertFalse(bounds.isEmpty)
            XCTAssertEqual(difference(accepted, expected), 0)
            let center = try XCTUnwrap(built.1.first { $0.address == point.column })
            _ = try await renderer.install([center], documentRevision: change.revision)
            let partial = try await pixels(renderer, frame)
            XCTAssertEqual(difference(partial, expected), 0)
            let waitingAfterCenter = await renderer.pendingPreviewBounds
            XCTAssertFalse(waitingAfterCenter.isEmpty)
            _ = try await renderer.install(built.1.filter { $0.address != point.column }, documentRevision: change.revision)
            let installed = try await pixels(renderer, frame)
            XCTAssertEqual(difference(installed, expected), 0)
            let waiting = await renderer.pendingPreviewBounds
            XCTAssertTrue(waiting.isEmpty)
            let undone = try await document.undo(id: UUID())
            var undoColumns: [ColumnAddress: ChunkColumn] = [:]
            for address in inputs.keys { undoColumns[address] = try await document.column(address) }
            let undoPackets = try await Task.detached { [undoColumns] in try Self.packets(undoColumns, materials: materials) }.value
            await renderer.invalidate(undone.affected, documentRevision: undone.revision)
            _ = try await renderer.install(undoPackets, documentRevision: undone.revision)
            let undoFrame = try await pixels(renderer, frame)
            XCTAssertEqual(difference(undoFrame, original), 0)
            let redone = try await document.redo(id: UUID())
            var redoColumns: [ColumnAddress: ChunkColumn] = [:]
            for address in inputs.keys { redoColumns[address] = try await document.column(address) }
            let redoPackets = try await Task.detached { [redoColumns] in try Self.packets(redoColumns, materials: materials) }.value
            await renderer.invalidate(redone.affected, documentRevision: redone.revision)
            _ = try await renderer.install(redoPackets, documentRevision: redone.revision)
            let redoFrame = try await pixels(renderer, frame)
            XCTAssertEqual(difference(redoFrame, expected), 0)
            XCTAssertEqual(redoColumns[point.column]?.entities.first?.data, .compound(data))
            let history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
        } catch {
            await renderer.finish()
            await reference.finish()
            throw error
        }
        await renderer.finish()
        await reference.finish()
    }

    private func bed(at point: BlockPosition, facing: String?) -> [BlockPosition: BlockState] {
        guard let facing else { return [:] }
        let step = facing == "north" ? SIMD3(0, 0, 1) : SIMD3(-1, 0, 0)
        return [
            point: BlockState(name: "minecraft:red_bed", properties: ["facing": facing, "part": "head", "occupied": "true"]),
            point + step: BlockState(name: "minecraft:red_bed", properties: ["facing": facing, "part": "foot", "occupied": "true"]),
        ]
    }

    private nonisolated static func packets(_ columns: [ColumnAddress: ChunkColumn], materials: MaterialLibrary) throws -> [TerrainPacket] {
        guard let models = materials.objects else { throw WorldError.invalid("Fixture entity models are unavailable") }
        return try columns.keys.sorted().map { address in
            let column = columns[address]!
            return try ObjectMesher(library: models, materials: materials).attach(
                to: TerrainMesher.build(column, neighbors: columns, materials: materials), column: column, neighbors: columns)
        }
    }

    private func pixels(_ renderer: MetalRenderer, _ frame: DrawableFrame) async throws -> [UInt8] {
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
        let texture = frame.texture
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return bytes
    }

    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
        stride(from: 0, to: min(a.count, b.count), by: 4).reduce(0) { count, offset in
            count + ((0..<3).contains { abs(Int(a[offset + $0]) - Int(b[offset + $0])) > 8 } ? 1 : 0)
        }
    }
}
