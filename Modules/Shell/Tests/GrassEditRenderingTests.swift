import Assets
import Document
import Editing
import Formats
import Meshing
import Metal
import Rendering
import RenderStyle
import TestSupport
import WorldModel
import XCTest
import simd

@MainActor final class GrassEditRenderingTests: XCTestCase {
    func testRepeatedExpansionAndMoveKeepWorldLightingAcrossPreviewAcceptanceAndInstallation() async throws {
        let materials = try TestResources.java1211Materials(),device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,width: 192,height: 144,mipmapped: false)
        descriptor.storageMode = .shared; descriptor.usage = [.renderTarget,.shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let initial = try columns(),addresses = Set(initial.keys)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory-grass/"+UUID().uuidString)) { address in
            initial[address].map { DocumentSource(column: $0,digest: Data([1])) }
        }
        let renderer = try MetalRenderer(device: device,materials: materials,openedAt: 0)
        let reference = try MetalRenderer(device: device,materials: materials,openedAt: 0)
        _ = await renderer.retain(addresses,revision: 1)
        _ = await reference.retain(addresses,revision: 1)
        func packets(_ columns: [ColumnAddress:ChunkColumn]) -> [TerrainPacket] {
            columns.keys.sorted().map { TerrainMesher.build(columns[$0]!,neighbors: columns,materials: materials) }
        }
        _ = try await renderer.install(packets(initial),documentRevision: 0)
        let editing = EditingSession(document: document,showPreview: { try await renderer.preparePreview($0) }) { _ in }
        editing.exportMaterials = materials; editing.setApplyImmediately(false)
        let source = BlockSelection(.init(x: 0,y: 80,z: 2),.init(x: 15,y: 80,z: 3))
        var baseline = try await frames(renderer,target: target)
        for step in 0..<4 {
            editing.select(step < 2 ? source : BlockSelection(.init(x: 4,y: 80,z: 2),.init(x: 4,y: 80,z: 2)))
            if step < 2 { editing.blockTransform.expand(along: .x,by: (step+1)*16,in: editing) }
            else { editing.blockTransform.move(.init(x: 4,y: 82,z: 2),in: editing) }
            editing.blockTransform.finish(in: editing,immediately: false)
            await editing.blockTransform.waitUntilIdle(); await editing.previewWork.wait()
            let preview = try XCTUnwrap(editing.presentedPreview?.render,editing.previewFailure ?? editing.previewDetail)
            let active = try await frames(renderer,target: target,preview: preview)
            if step == 2 {
                editing.cancel(); await editing.waitForAction(); await editing.previewWork.wait()
                let cancelled = try await frames(renderer,target: target)
                assertFrames(cancelled,baseline,label: "Cancel")
                continue
            }
            editing.apply(); await editing.waitForAction(); await editing.previewWork.wait()
            let revision = await document.revision
            var current: [ColumnAddress:ChunkColumn] = [:]
            for address in addresses { current[address] = try await document.column(address) }
            let installedPackets = packets(current)
            _ = try await reference.install(installedPackets,documentRevision: revision)
            let expected = try await frames(reference,target: target)
            assertFrames(active,expected,label: "Active preview, step \(step)")
            await renderer.invalidate(addresses,documentRevision: revision)
            await renderer.commitPreview(preview,revision: revision,addresses: addresses)
            let accepted = try await frames(renderer,target: target)
            assertFrames(accepted,expected,label: "Accepted preview, step \(step)")
            _ = try await renderer.install(installedPackets.filter { $0.address.x == 1 },documentRevision: revision)
            let partial = try await frames(renderer,target: target)
            assertFrames(partial,expected,label: "Partial installation, step \(step)")
            _ = try await renderer.install(installedPackets,documentRevision: revision)
            let installed = try await frames(renderer,target: target)
            assertFrames(installed,expected,label: "Installed terrain, step \(step)")
            editing.undo(); await editing.waitForAction()
            var undone: [ColumnAddress:ChunkColumn] = [:]
            for address in addresses { undone[address] = try await document.column(address) }
            _ = try await renderer.install(packets(undone),documentRevision: await document.revision)
            let undo = try await frames(renderer,target: target)
            assertFrames(undo,baseline,label: "Undo, step \(step)")
            editing.redo(); await editing.waitForAction()
            _ = try await renderer.install(installedPackets,documentRevision: await document.revision)
            let redo = try await frames(renderer,target: target)
            assertFrames(redo,expected,label: "Redo, step \(step)")
            baseline = expected
        }
        let untouched = try await document.column(.init(x: 5,z: 0))
        XCTAssertEqual(untouched,initial[.init(x: 5,z: 0)])
        await editing.finish(); await renderer.finish(); await reference.finish()
    }

    private func columns() throws -> [ColumnAddress:ChunkColumn] {
        let grass = try BlockCatalog.resolve("grass_block"),dirt = try BlockCatalog.resolve("dirt")
        let light = Dictionary(uniqueKeysWithValues: (4...6).map { ($0,SavedLightSection(sky: Data(repeating: 255,count: 2048),block: Data(repeating: 0,count: 2048))) })
        var columns: [ColumnAddress:ChunkColumn] = [:]
        for z in -1...1 { for x in -1...6 {
            let address = ColumnAddress(x: x,z: z)
            var floor = [UInt16](repeating: 0,count: 4096),surface = floor
            for index in 3840..<4096 { floor[index] = 1 }
            if z == 0,x == 0 || x == 5 { for z in 2...3 { for x in 0..<16 { surface[x+z*16] = 2 } } }
            surface[1+4*16] = x == 1 && z == 0 ? 1 : 0
            columns[address] = ChunkColumn(address: address,dataVersion: 3955,sections: [
                4:SectionPage(y: 4,palette: [.air,dirt,grass],indices: floor),
                5:SectionPage(y: 5,palette: [.air,dirt,grass],indices: surface)
            ],sourceBytes: 1,fingerprint: 1,light: light)
        } }
        return columns
    }

    private func frames(_ renderer: MetalRenderer,target: any MTLTexture,preview: RenderPreview? = nil) async throws -> [[UInt8]] {
        let focus = SIMD3<Double>(24,80,3)
        var result: [[UInt8]] = []
        for reference in [false,true] { for direction in [SIMD3<Float>(0.8,0.4,1),SIMD3(0.81,0.41,1),SIMD3(-0.8,0.4,-1)] {
            let eye = focus+SIMD3<Double>(simd_normalize(direction))*40
            let camera = CameraSnapshot(position: eye,forward: simd_normalize(SIMD3<Float>(focus-eye)),aspect: 4/3,inputAt: nil,orthographicSpan: 26)
            var frame = DrawableFrame(texture: target,camera: camera,preview: preview)
            frame.dimensionID = "minecraft:overworld"; frame.referenceTerrain = reference; frame.time = 0
            frame.view.dayTime = 267; frame.view.brightness = 0.24; frame.view.savedLighting = true
            frame.view.animatedTextures = false; frame.view.weatherMode = .clear; frame.view.clouds = false; frame.view.distanceFog = false
            let failure: String? = await withCheckedContinuation { done in
                Task { await renderer.draw(frame) { _,error in done.resume(returning: error) } }
            }
            if let failure { throw WorldError.invalid(failure) }
            var pixels = [UInt8](repeating: 0,count: target.width*target.height*4)
            target.getBytes(&pixels,bytesPerRow: target.width*4,from: MTLRegionMake2D(0,0,target.width,target.height),mipmapLevel: 0)
            result.append(pixels)
        } }
        return result
    }

    private func assertFrames(_ actual: [[UInt8]],_ expected: [[UInt8]],label: String,file: StaticString = #filePath,line: UInt = #line) {
        XCTAssertEqual(actual.count,expected.count,file: file,line: line)
        for (view,(a,b)) in zip(actual,expected).enumerated() {
            let changed = stride(from: 0,to: a.count,by: 4).reduce(0) { count,offset in
                count+((0..<3).contains { abs(Int(a[offset+$0])-Int(b[offset+$0])) > 8 } ? 1 : 0)
            }
            XCTAssertEqual(changed,0,"\(label), view \(view)",file: file,line: line)
        }
    }
}
