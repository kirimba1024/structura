import Analysis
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

@MainActor final class LeafTransitionProbe: XCTestCase {
    private let directions: [SIMD3<Float>] = [SIMD3(0.8,0.4,1),SIMD3(-0.8,0.4,-1),SIMD3(0.3,-0.2,1)]

    func testCapturePaintPreviewApplyPartialInstallUndoAndRedo() async throws {
        let materials = try TestResources.java1211Materials(),device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,width: 320,height: 240,mipmapped: false)
        descriptor.storageMode = .shared; descriptor.usage = [.renderTarget,.shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let output = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"].map { URL(fileURLWithPath: $0) }
        var report: [[String:Any]] = []
        let changes = [("plant","stone","oak_leaves"),("erase","oak_leaves","air"),("replace","oak_leaves","spruce_leaves"),("opaque","oak_leaves","stone")]
        for center in [BlockPosition(x: 8,y: 8,z: 8),BlockPosition(x: 15,y: 15,z: 15)] {
            for (name,beforeState,afterState) in changes {
                let before = try columns(center: center,state: beforeState),addresses = Set(before.keys)
                let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory-leaf-transition/"+UUID().uuidString)) { address in
                    before[address].map { DocumentSource(column: $0,digest: Data([1])) }
                }
                let replacement = try BlockCatalog.resolve("minecraft:"+afterState)
                let edits = [RegionEdit(selection: BlockSelection(center,center),state: replacement)]
                let preparation = try await document.prepareEdit(edits,label: name,context: addresses)
                let preview = try EditPreview.geometry(EditPreview.groups(edits),before: preparation.before,after: preparation.after,materials: materials)
                let oldPackets = packets(before,materials: materials),newPackets = packets(preparation.after,materials: materials)
                let renderer = try MetalRenderer(device: device,materials: materials,openedAt: 0),reference = try MetalRenderer(device: device,materials: materials,openedAt: 0)
                _ = await renderer.retain(addresses,revision: 1); _ = await reference.retain(addresses,revision: 1)
                _ = try await renderer.install(oldPackets,documentRevision: 0); _ = try await reference.install(newPackets,documentRevision: 1)
                let preparedValue = try await renderer.preparePreview(preview),prepared = try XCTUnwrap(preparedValue)
                let base = await frames(renderer,texture: texture,center: center)
                let expected = await frames(reference,texture: texture,center: center)
                let remeshed = oldPackets.map { packet in
                    TerrainPacket(address: packet.address,opaque: Array(packet.opaque.reversed()),translucent: Array(packet.translucent.reversed()),minimumY: packet.minimumY,
                        maximumY: packet.maximumY,sourceFingerprint: packet.sourceFingerprint,approximateStates: packet.approximateStates,overlays: Array(packet.overlays.reversed()))
                }
                _ = try await renderer.install(remeshed,documentRevision: 0)
                let sameData = await frames(renderer,texture: texture,center: center)
                let shown = await frames(renderer,texture: texture,center: center,preview: prepared)
                let cancelled = await frames(renderer,texture: texture,center: center)
                let applied = try await document.apply(preparation.edit,id: UUID())
                XCTAssertNotNil(applied)
                let revision = await document.revision
                await renderer.invalidate(addresses,documentRevision: revision)
                await renderer.commitPreview(prepared,revision: revision,addresses: addresses)
                let accepted = await frames(renderer,texture: texture,center: center)
                _ = try await renderer.install(newPackets.filter { $0.address == center.column },documentRevision: revision)
                let partial = await frames(renderer,texture: texture,center: center)
                _ = try await renderer.install(newPackets,documentRevision: revision)
                let final = await frames(renderer,texture: texture,center: center)
                let stale = try await renderer.install(oldPackets,documentRevision: 0)
                XCTAssertNil(stale)
                let afterStale = await frames(renderer,texture: texture,center: center)
                _ = try await document.undo(id: UUID())
                let undone = try await current(document,addresses: addresses)
                _ = try await renderer.install(packets(undone,materials: materials),documentRevision: await document.revision)
                let undo = await frames(renderer,texture: texture,center: center)
                _ = try await document.redo(id: UUID())
                let redone = try await current(document,addresses: addresses)
                _ = try await renderer.install(packets(redone,materials: materials),documentRevision: await document.revision)
                let redo = await frames(renderer,texture: texture,center: center)
                for view in directions.indices {
                    let metrics: [String:Any] = ["sample":name,"x":center.x,"y":center.y,"z":center.z,"view":view,"columns":addresses.count,
                        "preview_vertices":preview.vertices.count,"masked_cells":preview.replacedBlocks.count,
                        "same_data_remesh":difference(base[view],sameData[view]),"cancel":difference(base[view],cancelled[view]),
                        "preview_to_final":difference(shown[view],expected[view]),"accepted_to_final":difference(accepted[view],expected[view]),
                        "partial_to_final":difference(partial[view],expected[view]),"installed_to_reference":difference(final[view],expected[view]),
                        "late_old_install":difference(final[view],afterStale[view]),"undo":difference(base[view],undo[view]),"redo":difference(expected[view],redo[view])]
                    report.append(metrics)
                    XCTAssertEqual(difference(base[view],cancelled[view])["strong"],0)
                    XCTAssertEqual(difference(final[view],afterStale[view])["strong"],0)
                    XCTAssertEqual(difference(base[view],undo[view])["strong"],0)
                    XCTAssertEqual(difference(expected[view],redo[view])["strong"],0)
                    if let output,view == 0 {
                        for (stage,pixels) in [("before",base[view]),("preview",shown[view]),("accepted",accepted[view]),("partial",partial[view]),("final",final[view])] {
                            var rgba = pixels
                            for offset in stride(from: 0,to: rgba.count,by: 4) { rgba.swapAt(offset,offset+2) }
                            try ExportImages.png(rgba,width: texture.width,height: texture.height).write(to: output.appendingPathComponent("leaf-\(name)-\(center.x)-\(stage).png"))
                        }
                    }
                }
                await renderer.finish(); await reference.finish()
                if let output { try JSONSerialization.data(withJSONObject: report,options: [.prettyPrinted,.sortedKeys]).write(to: output.appendingPathComponent("leaf-transitions.json")) }
            }
        }
        XCTAssertEqual(report.count,24)
    }

    private func columns(center: BlockPosition,state: String) throws -> [ColumnAddress:ChunkColumn] {
        let leaf = try BlockCatalog.resolve("minecraft:oak_leaves"),stone = try BlockCatalog.resolve("minecraft:stone"),selected = try BlockCatalog.resolve("minecraft:"+state)
        var palette: [BlockState] = [.air,leaf,stone]
        if !palette.contains(selected) { palette.append(selected) }
        let selectedIndex = UInt16(try XCTUnwrap(palette.firstIndex(of: selected)))
        var pages: [ColumnAddress:[Int:[UInt16]]] = [:]
        for offset in [SIMD3(0,0,0),SIMD3(-1,0,0),SIMD3(1,0,0),SIMD3(0,0,-1),SIMD3(0,0,1),SIMD3(0,1,0),SIMD3(1,1,0),SIMD3(1,1,1)] {
            let point = center+offset,index: UInt16 = offset == .zero ? selectedIndex : offset.y > 0 && offset.x > 0 ? 2 : 1
            pages[point.column,default: [:]][point.section,default: [UInt16](repeating: 0,count: 4096)][point.index] = index
        }
        return Dictionary(uniqueKeysWithValues: pages.map { address,sections in
            let pages = Dictionary(uniqueKeysWithValues: sections.map { ($0.key,SectionPage(y: $0.key,palette: palette,indices: $0.value)) })
            return (address,ChunkColumn(address: address,dataVersion: 3955,sections: pages,sourceBytes: 0,fingerprint: 0))
        })
    }

    private func packets(_ columns: [ColumnAddress:ChunkColumn],materials: MaterialLibrary) -> [TerrainPacket] {
        columns.keys.sorted().map { TerrainMesher.build(columns[$0]!,neighbors: columns,materials: materials) }
    }

    private func current(_ document: WorldDocument,addresses: Set<ColumnAddress>) async throws -> [ColumnAddress:ChunkColumn] {
        var result: [ColumnAddress:ChunkColumn] = [:]
        for address in addresses { result[address] = try await document.column(address) }
        return result
    }

    private func frames(_ renderer: MetalRenderer,texture: any MTLTexture,center: BlockPosition,preview: RenderPreview? = nil) async -> [[UInt8]] {
        let focus = center.vector+SIMD3<Double>(0.5,0.5,0.5)
        var result: [[UInt8]] = []
        for direction in directions {
            let eye = focus+SIMD3<Double>(simd_normalize(direction))*8
            let camera = CameraSnapshot(position: eye,forward: simd_normalize(SIMD3<Float>(focus-eye)),aspect: 4/3,inputAt: nil)
            var frame = DrawableFrame(texture: texture,camera: camera,preview: preview)
            frame.time = 0; frame.view.animatedTextures = false; frame.view.weatherMode = .clear; frame.view.clouds = false
            await withCheckedContinuation { (done: CheckedContinuation<Void,Never>) in Task { await renderer.draw(frame) { _,error in XCTAssertNil(error); done.resume() } } }
            var pixels = [UInt8](repeating: 0,count: texture.width*texture.height*4)
            texture.getBytes(&pixels,bytesPerRow: texture.width*4,from: MTLRegionMake2D(0,0,texture.width,texture.height),mipmapLevel: 0)
            result.append(pixels)
        }
        return result
    }

    private func difference(_ a: [UInt8],_ b: [UInt8]) -> [String:Int] {
        var any = 0,strong = 0
        for offset in stride(from: 0,to: a.count,by: 4) {
            let delta = (0..<3).map { abs(Int(a[offset+$0])-Int(b[offset+$0])) }.max()!
            if delta > 0 { any += 1 }
            if delta > 8 { strong += 1 }
        }
        return ["any":any,"strong":strong]
    }
}
