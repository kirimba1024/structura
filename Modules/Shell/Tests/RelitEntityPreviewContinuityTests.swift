import Assets
import Document
import Formats
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@MainActor final class RelitEntityPreviewContinuityTests: XCTestCase {
    func testRemovingTorchKeepsCreatureLightContinuousThroughPreviewCancelApplyAndHistory() async throws {
        try await verifyTorch(removing: true)
    }

    func testAddingTorchKeepsCreatureLightContinuousThroughPreviewCancelApplyAndHistory() async throws {
        try await verifyTorch(removing: false)
    }

    private func verifyTorch(removing: Bool) async throws {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let point = BlockPosition(x: 8, y: 4, z: 8)
        let torch = BlockState(name: "minecraft:torch", properties: [:])
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        var states: [BlockPosition: BlockState] = removing ? [point: torch] : [:]
        for address in [point.column] + point.column.neighbors {
            for z in 0..<16 {
                for x in 0..<16 { states[.init(x: address.x * 16 + x, y: 3, z: address.z * 16 + z)] = stone }
            }
        }
        var columns = MeshColumnsFixture.columns(states, around: point) { cell in
            guard removing, cell.y > 3 else { return 0 }
            return UInt8(max(0, 14 - abs(cell.x - point.x) - abs(cell.y - point.y) - abs(cell.z - point.z)))
        }
        var pig = try EntityCreation(identifier: "minecraft:pig").build(at: SIMD3(10.5, 4, 8.5), dataVersion: 3955)
        if case .compound(var data) = pig {
            data["ForeignLong"] = .long(9_007_199_254_740_993)
            data["ForeignEmpty"] = .list(type: 4, [])
            pig = .compound(data)
        }
        columns[point.column]?.entities = try WorldEntity.read(.list(type: 10, [pig]))
        let inputs = columns
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/relit-preview-" + UUID().uuidString)) { address in
            inputs[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let edit = RegionEdit(selection: BlockSelection(point, point), state: removing ? .air : torch)
        let prepared = try await document.prepareEdit([edit], label: removing ? "Erase torch" : "Place torch", context: Set(inputs.keys))
        let before = try XCTUnwrap(prepared.before[point.column])
        let after = try XCTUnwrap(prepared.after[point.column])
        XCTAssertEqual(before.entities, after.entities)
        XCTAssertEqual(before.savedLight(x: 10, y: 5, z: 8), removing ? 11 : 0)
        XCTAssertEqual(after.savedLight(x: 10, y: 5, z: 8), removing ? 0 : 11)
        let built = try await Task.detached {
            var geometry = try EditPreview.geometry(
                EditPreview.groups([edit]), before: prepared.before, after: prepared.after, materials: materials
            ).destinationOnly()
            geometry.remeshColumns = prepared.edit.remeshColumns
            return (
                try Self.packets(prepared.before, materials: materials), try Self.packets(prepared.after, materials: materials), geometry
            )
        }.value
        let beforePackets = built.0
        let afterPackets = built.1
        let geometry = built.2
        XCTAssertEqual(geometry.changedCells, 1)
        XCTAssertTrue(geometry.replacedEntities.contains(try EntityTree.renderKey(XCTUnwrap(before.entities.first))))
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0, diagnostics: .off)
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0, diagnostics: .off)
        do {
            let retained = Set(inputs.keys)
            _ = await renderer.retain(retained, revision: 1)
            _ = await reference.retain(retained, revision: 1)
            _ = try await renderer.install(beforePackets, documentRevision: 0)
            _ = try await reference.install(afterPackets, documentRevision: 1)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = [.renderTarget, .shaderRead]
            let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
            let focus = SIMD3<Double>(10.5, 4.6, 8.5)
            let eye = focus + SIMD3(5, 1, 0.2)
            let camera = CameraSnapshot(
                position: eye, forward: simd_normalize(SIMD3<Float>(focus - eye)), aspect: 1, inputAt: nil, orthographicSpan: 2)
            var frame = DrawableFrame(texture: target, camera: camera)
            frame.time = 0
            frame.view.savedLighting = true
            frame.view.animatedTextures = false
            frame.view.weatherMode = .clear
            frame.view.clouds = false
            frame.view.distanceFog = false
            let original = try await pixels(renderer, frame)
            let expected = try await pixels(reference, frame)
            XCTAssertGreaterThan(difference(original, expected), 0)
            let preparedPreview = try await renderer.preparePreview(geometry)
            let preview = try XCTUnwrap(preparedPreview)
            var previewFrame = frame
            previewFrame.preview = preview
            let shown = try await pixels(renderer, previewFrame)
            XCTAssertEqual(difference(shown, expected), 0)
            let cancelled = try await pixels(renderer, frame)
            XCTAssertEqual(difference(cancelled, original), 0)
            let applied = try await document.apply(prepared.edit, id: UUID())
            let change = try XCTUnwrap(applied)
            XCTAssertEqual(change.commandID, prepared.edit.identifier)
            await renderer.invalidate(change.affected, documentRevision: change.revision)
            await renderer.commitPreview(preview, revision: change.revision, addresses: change.affected, erasing: removing)
            let accepted = try await pixels(renderer, frame)
            XCTAssertEqual(difference(accepted, expected), 0)
            let center = try XCTUnwrap(afterPackets.first { $0.address == point.column })
            _ = try await renderer.install([center], documentRevision: change.revision)
            let partial = try await pixels(renderer, frame)
            XCTAssertEqual(difference(partial, expected), 0)
            _ = try await renderer.install(afterPackets.filter { $0.address != point.column }, documentRevision: change.revision)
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
            XCTAssertEqual(redoColumns[point.column]?.entities, before.entities)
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
