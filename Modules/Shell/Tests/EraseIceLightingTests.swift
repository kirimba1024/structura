import Analysis
import Assets
import Document
import Formats
import Meshing
import Metal
import RenderStyle
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@MainActor final class EraseIceLightingTests: XCTestCase {
    func testAnOpenedPitIsRelitInPreviewAcceptedAndInstalledFrames() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let point = BlockPosition(x: 15, y: 16, z: 8)
        var blocks: [BlockPosition: BlockState] = [:]
        for address in [point.column] + point.column.neighbors {
            for y in 14...16 {
                for z in 0..<16 {
                    for x in 0..<16 {
                        blocks[.init(x: address.x * 16 + x, y: y, z: address.z * 16 + z)] = .init(name: "minecraft:stone", properties: [:])
                    }
                }
            }
        }
        let originals = MeshColumnsFixture.columns(blocks, around: point) { $0.y >= 17 ? 0xf0 : 0 }
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/relit-pit-" + UUID().uuidString)) {
            originals[$0].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let edit = RegionEdit(selection: .init(point + SIMD3(0, -1, 0), point + SIMD3(1, 0, 1)), state: .air)
        let prepared = try await document.prepareEdit([edit], label: "Erase pit", context: Set(originals.keys))
        let rendered: Set<ColumnAddress> = [point.column, point.column.offset(1, 0)]
        let groups = try EditPreview.groups([edit])
        var geometry = try EditPreview.geometry(groups, before: prepared.before, after: prepared.after, materials: materials).destinationOnly()
        geometry.remeshColumns = prepared.edit.remeshColumns
        func packets(_ columns: [ColumnAddress: ChunkColumn]) throws -> [TerrainPacket] {
            try rendered.sorted().map { TerrainMesher.build(try XCTUnwrap(columns[$0]), neighbors: columns, materials: materials, merge: false) }
        }
        let before = try packets(originals)
        let after = try packets(prepared.after)
        var stale = prepared.after
        for address in stale.keys { stale[address]?.light = originals[address]?.light }
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        _ = await renderer.retain(rendered, revision: 1)
        _ = await reference.retain(rendered, revision: 1)
        _ = try await renderer.install(before, documentRevision: 0)
        _ = try await reference.install(try packets(stale), documentRevision: 1)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        var old: [[UInt8]] = []
        for path in [false, true] { old.append(await pixels(reference, texture: texture, reference: path)) }
        _ = try await reference.install(after, documentRevision: 2)
        let preparedPreview = try await renderer.preparePreview(geometry)
        let ready = try XCTUnwrap(preparedPreview)
        var expected: [[UInt8]] = []
        for (index, path) in [false, true].enumerated() {
            let actual = await pixels(reference, texture: texture, reference: path)
            expected.append(actual)
            XCTAssertGreaterThan(difference(old[index], actual), 32)
            let preview = await pixels(renderer, texture: texture, reference: path, preview: ready)
            XCTAssertEqual(difference(preview, actual), 0)
        }
        let applied = try await document.apply(prepared.edit, id: UUID())
        let accepted = try XCTUnwrap(applied)
        await renderer.invalidate(accepted.affected, documentRevision: accepted.revision)
        await renderer.commitPreview(ready, revision: accepted.revision, addresses: accepted.affected)
        for (index, path) in [false, true].enumerated() {
            let actual = await pixels(renderer, texture: texture, reference: path)
            XCTAssertEqual(difference(actual, expected[index]), 0)
        }
        _ = try await renderer.install(after, documentRevision: accepted.revision)
        for (index, path) in [false, true].enumerated() {
            let actual = await pixels(renderer, texture: texture, reference: path)
            XCTAssertEqual(difference(actual, expected[index]), 0)
        }
        if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            var image = [UInt8](repeating: 255, count: 192 * 96 * 4)
            for y in 0..<96 {
                for (column, frame) in [old[0], expected[0]].enumerated() {
                    image.replaceSubrange((y * 192 + column * 96) * 4..<(y * 192 + column * 96 + 96) * 4, with: frame[y * 96 * 4..<(y + 1) * 96 * 4])
                }
            }
            for offset in stride(from: 0, to: image.count, by: 4) { image.swapAt(offset, offset + 2) }
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try ExportImages.png(image, width: 192, height: 96).write(to: URL(fileURLWithPath: folder).appendingPathComponent("erase-pit-relighting.png"))
        }
        await renderer.finish()
        await reference.finish()
    }

    func testNativeBrightCornerAndDerivedLightSurviveErasePreviewApplyAndUndoRedo() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let removed = BlockPosition(x: 15, y: 16, z: 8)
        let icePoint = removed + SIMD3(0, -1, 0)
        let originals = MeshColumnsFixture.columns(
            [icePoint: BlockState(name: "minecraft:ice", properties: [:]), removed: BlockState(name: "minecraft:stone", properties: [:])], around: removed
        ) { $0 == removed ? 0xf0 : 0 }
        let rendered: Set<ColumnAddress> = [removed.column, removed.column.offset(1, 0)]
        let raw = MeshColumnsFixture.replacingBlocks([icePoint: .init(name: "minecraft:ice", properties: [:])], in: originals)
        let rawPacket = TerrainMesher.build(try XCTUnwrap(raw[removed.column]), neighbors: raw, materials: materials, merge: false)
        let rawTop = try XCTUnwrap(rawPacket.translucent.first { $0.position == RenderPackPosition(15, 15, 8) && $0.surface >> 16 & 7 == 3 })
        XCTAssertEqual(rawTop.savedLight, 0xf0f0_f0f0)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/erase-zero-light-" + UUID().uuidString)) {
            originals[$0].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let edit = RegionEdit(selection: BlockSelection(removed, removed), state: .air)
        let prepared = try await document.prepareEdit([edit], label: "Erase", context: Set(originals.keys))
        for (address, column) in originals { XCTAssertEqual(prepared.before[address]?.light, column.light) }
        let groups = try EditPreview.groups([edit])
        var geometry = try EditPreview.geometry(groups, before: prepared.before, after: prepared.after, materials: materials).destinationOnly()
        geometry.remeshColumns = prepared.edit.remeshColumns
        let beforePackets = try rendered.sorted().map {
            TerrainMesher.build(try XCTUnwrap(originals[$0]), neighbors: originals, materials: materials, merge: false)
        }
        let afterPackets = try rendered.sorted().map {
            TerrainMesher.build(try XCTUnwrap(prepared.after[$0]), neighbors: prepared.after, materials: materials, merge: false)
        }
        let position = RenderPackPosition(15, 15, 8)
        func referencePackets(_ light: UInt32) -> [TerrainPacket] {
            afterPackets.map { packet in
                func corrected(_ quads: [TerrainQuad]) -> [TerrainQuad] {
                    quads.map { quad in
                        let top = packet.address == removed.column && quad.position == position && quad.surface >> 16 & 7 == 3
                        return TerrainQuad(
                            position: quad.position, surface: quad.surface, tint: quad.tint, shape: quad.shape, light: top ? light : quad.savedLight)
                    }
                }
                return TerrainPacket(
                    address: packet.address, opaque: corrected(packet.opaque), translucent: corrected(packet.translucent), minimumY: packet.minimumY,
                    maximumY: packet.maximumY, sourceFingerprint: packet.sourceFingerprint, approximateStates: packet.approximateStates,
                    overlays: corrected(packet.overlays), issues: packet.issues)
            }
        }
        let top = try XCTUnwrap(afterPackets.flatMap(\.translucent).first { $0.position == position && $0.surface >> 16 & 7 == 3 })
        XCTAssertEqual(top.savedLight, 0xe0e0_e0e0)
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        _ = await renderer.retain(rendered, revision: 1)
        _ = await reference.retain(rendered, revision: 1)
        _ = try await renderer.install(beforePackets, documentRevision: 0)
        _ = try await reference.install(referencePackets(0x4040_4040), documentRevision: 1)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        var wrong: [[UInt8]] = []
        for path in [false, true] { wrong.append(await pixels(reference, texture: texture, reference: path)) }
        _ = try await reference.install(referencePackets(0xe0e0_e0e0), documentRevision: 2)
        let ready = try await renderer.preparePreview(geometry)
        let preview = try XCTUnwrap(ready)
        var expected: [[UInt8]] = []
        var original: [[UInt8]] = []
        var shown: [[UInt8]] = []
        for (index, path) in [false, true].enumerated() {
            expected.append(await pixels(reference, texture: texture, reference: path))
            original.append(await pixels(renderer, texture: texture, reference: path))
            shown.append(await pixels(renderer, texture: texture, reference: path, preview: preview))
            XCTAssertGreaterThan(difference(wrong[index], expected[index]), 8)
            XCTAssertEqual(difference(shown[index], expected[index]), 0)
        }
        let applied = try await document.apply(prepared.edit, id: UUID())
        let change = try XCTUnwrap(applied)
        await renderer.invalidate(change.affected, documentRevision: change.revision)
        await renderer.commitPreview(preview, revision: change.revision, addresses: change.affected)
        var accepted: [[UInt8]] = []
        var installed: [[UInt8]] = []
        for (index, path) in [false, true].enumerated() {
            accepted.append(await pixels(renderer, texture: texture, reference: path))
            XCTAssertEqual(difference(accepted[index], expected[index]), 0)
        }
        _ = try await renderer.install(afterPackets, documentRevision: change.revision)
        for (index, path) in [false, true].enumerated() {
            installed.append(await pixels(renderer, texture: texture, reference: path))
            XCTAssertEqual(difference(installed[index], expected[index]), 0)
        }
        for undo in [true, false] {
            let travel = try await (undo ? document.undo(id: UUID()) : document.redo(id: UUID()))
            var columns = originals
            for address in originals.keys { columns[address] = try await document.column(address) }
            for (address, column) in columns { XCTAssertEqual(column.light, undo ? originals[address]?.light : prepared.after[address]?.light) }
            let packets = try rendered.sorted().map { TerrainMesher.build(try XCTUnwrap(columns[$0]), neighbors: columns, materials: materials, merge: false) }
            await renderer.invalidate(travel.affected, documentRevision: travel.revision)
            _ = try await renderer.install(packets, documentRevision: travel.revision)
            for (index, path) in [false, true].enumerated() {
                let actual = await pixels(renderer, texture: texture, reference: path)
                XCTAssertEqual(difference(actual, undo ? original[index] : expected[index]), 0)
            }
        }
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.cursor, 1)
        if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            let frames = [wrong[0], expected[0], shown[0], accepted[0], installed[0]]
            var rgba = [UInt8](repeating: 255, count: 96 * frames.count * 96 * 4)
            for (column, frame) in frames.enumerated() {
                for y in 0..<96 {
                    let start = (y * 96 * frames.count + column * 96) * 4
                    rgba.replaceSubrange(start..<start + 96 * 4, with: frame[(y * 96 * 4)..<((y + 1) * 96 * 4)])
                }
            }
            for index in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(index, index + 2) }
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try ExportImages.png(rgba, width: 96 * frames.count, height: 96).write(
                to: URL(fileURLWithPath: folder).appendingPathComponent("erase-zero-light.png"))
        }
        print("STRUCTURA_ERASE_ZERO_LIGHT=paths=2,pixel_comparisons=10,native_bright_top=true,source_samples_preserved=true,derived_light=true")
        await renderer.finish()
        await reference.finish()
    }

    func testExposedNativeIceKeepsItsSavedLightAcrossPreviewAcceptanceAndSectionAndChunkSeams() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let removed = BlockPosition(x: 15, y: 16, z: 8)
        let ice = BlockState(name: "minecraft:ice", properties: [:])
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let addresses = Set([removed.column] + removed.column.neighbors)
        let rendered = Set([removed.column, removed.column.offset(1, 0)])
        for sky in [UInt8(0xff), 0x00] {
            var columns: [ColumnAddress: ChunkColumn] = [:]
            for address in addresses {
                var lower = [UInt16](repeating: 0, count: 4096)
                var upper = [UInt16](repeating: 0, count: 4096)
                for point in [BlockPosition(x: 15, y: 15, z: 8), .init(x: 16, y: 15, z: 8)] where point.column == address { lower[point.index] = 1 }
                if removed.column == address { upper[removed.index] = 2 }
                let light = Dictionary(
                    uniqueKeysWithValues: (-1...2).map { y in
                        (y, SavedLightSection(sky: Data(repeating: sky, count: 2048), block: Data(repeating: 0, count: 2048)))
                    })
                columns[address] = ChunkColumn(
                    address: address, dataVersion: 3955,
                    sections: [
                        0: SectionPage(y: 0, palette: [.air, ice, stone], indices: lower),
                        1: SectionPage(y: 1, palette: [.air, ice, stone], indices: upper),
                    ],
                    sourceBytes: 0, fingerprint: 0, light: light)
            }
            let originals = columns
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/erase-ice-" + UUID().uuidString)) {
                originals[$0].map { DocumentSource(column: $0, digest: Data([1])) }
            }
            let edit = RegionEdit(selection: BlockSelection(removed, removed), state: .air)
            let prepared = try await document.prepareEdit([edit], label: "Erase", context: addresses)
            for address in rendered {
                XCTAssertEqual(prepared.after[address]?.light, originals[address]?.light)
            }
            let groups = try EditPreview.groups([edit])
            let result = try await Task.detached {
                var geometry = try EditPreview.geometry(groups, before: prepared.before, after: prepared.after, materials: materials).destinationOnly()
                geometry.remeshColumns = prepared.edit.remeshColumns
                return geometry
            }.value
            let beforePackets = try await Task.detached {
                try rendered.sorted().map { address in
                    TerrainMesher.build(try XCTUnwrap(originals[address]), neighbors: originals, materials: materials, merge: false)
                }
            }.value
            let after = prepared.after
            let afterPackets = try await Task.detached {
                try rendered.sorted().map { address in
                    TerrainMesher.build(try XCTUnwrap(after[address]), neighbors: after, materials: materials, merge: false)
                }
            }.value
            XCTAssertTrue(beforePackets.allSatisfy { !$0.missingSavedLight })
            XCTAssertTrue(afterPackets.allSatisfy { !$0.missingSavedLight })
            let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
            let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0)
            _ = await renderer.retain(rendered, revision: 1)
            _ = await reference.retain(rendered, revision: 1)
            _ = try await renderer.install(beforePackets, documentRevision: 0)
            _ = try await reference.install(afterPackets, documentRevision: 1)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = [.renderTarget, .shaderRead]
            let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
            let ready = try await renderer.preparePreview(result)
            let preview = try XCTUnwrap(ready)
            for path in [false, true] {
                let expected = await pixels(reference, texture: texture, reference: path)
                let original = await pixels(renderer, texture: texture, reference: path)
                if sky != 0 { XCTAssertGreaterThan(difference(original, expected), 8) }
                let shown = await pixels(renderer, texture: texture, reference: path, preview: preview)
                XCTAssertEqual(difference(shown, expected), 0, "Preview sky=\(sky), reference=\(path)")
            }
            let accepted = try await document.apply(prepared.edit, id: UUID())
            let change = try XCTUnwrap(accepted)
            await renderer.invalidate(change.affected, documentRevision: change.revision)
            await renderer.commitPreview(preview, revision: change.revision, addresses: change.affected)
            for path in [false, true] {
                let expected = await pixels(reference, texture: texture, reference: path)
                let pending = await pixels(renderer, texture: texture, reference: path)
                XCTAssertEqual(difference(pending, expected), 0, "Accepted sky=\(sky), reference=\(path)")
            }
            _ = try await renderer.install(afterPackets, documentRevision: change.revision)
            for path in [false, true] {
                let expected = await pixels(reference, texture: texture, reference: path)
                let installed = await pixels(renderer, texture: texture, reference: path)
                XCTAssertEqual(difference(installed, expected), 0, "Installed sky=\(sky), reference=\(path)")
            }
            let status = await document.history()
            XCTAssertEqual(status.entries.count, 1)
            XCTAssertEqual(status.cursor, 1)
            await renderer.finish()
            await reference.finish()
        }
    }

    private func pixels(_ renderer: MetalRenderer, texture: any MTLTexture, reference: Bool, preview: RenderPreview? = nil) async -> [UInt8] {
        let camera = CameraSnapshot(position: SIMD3(16, 21, 8.5), forward: simd_normalize(SIMD3(0, -1, 0.001)), aspect: 1, inputAt: nil, orthographicSpan: 4)
        var frame = DrawableFrame(texture: texture, camera: camera, preview: preview)
        frame.time = 0
        frame.effectTime = 0
        frame.dimensionID = "minecraft:overworld"
        frame.referenceTerrain = reference
        frame.view.savedLighting = true
        frame.view.dayTime = 6000
        frame.view.animatedTextures = false
        frame.view.clouds = false
        frame.view.weatherMode = .clear
        frame.view.distanceFog = false
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        XCTAssertNil(error)
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return bytes
    }

    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
        stride(from: 0, to: a.count, by: 4).reduce(0) { count, offset in
            count + ((0..<3).contains { abs(Int(a[offset + $0]) - Int(b[offset + $0])) > 8 } ? 1 : 0)
        }
    }
}
