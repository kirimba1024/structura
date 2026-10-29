import Analysis
import Assets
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

@MainActor final class DepthArtifactProbe: XCTestCase {
    private let directions: [SIMD3<Float>] = [SIMD3(0.8,0.4,1),SIMD3(-0.8,0.4,-1),SIMD3(1,0.08,0.17),SIMD3(0.15,1,0.35),SIMD3(0.3,-0.7,1)]
    private var output: URL { get throws { try TestResources.repositoryURL("build/investigations/2026-10-28-depth-artifacts") } }

    private func save(_ value: Any,_ name: String) throws {
        try JSONSerialization.data(withJSONObject: value,options: [.sortedKeys,.prettyPrinted]).write(to: output.appendingPathComponent(name+".json"))
    }

    private func entity(_ id: String,fields: [String:NBT] = [:]) throws -> WorldEntity {
        let base: [String:NBT] = ["id":.string("minecraft:"+id),"Pos":.list(type: 6,[.double(0.5),.double(0),.double(0.5)])]
        return try XCTUnwrap(WorldEntity.read(.list(type: 10,[.compound(base.merging(fields) { _,new in new })])).first)
    }

    private func clipboard(_ ids: [String]) throws -> BlockClipboard {
        let states = try ids.map { try BlockCatalog.resolve("minecraft:"+$0) }
        var palette: [BlockState] = []
        let indices = states.map { state -> UInt32 in
            if let index = palette.firstIndex(of: state) { return UInt32(index) }
            palette.append(state)
            return UInt32(palette.count-1)
        }
        return BlockClipboard(dataVersion: 3955,size: SIMD3(ids.count,1,1),palette: palette,indices: indices,objects: [])
    }

    private func metrics(_ mesh: SurfaceMesh) -> [String:Any] {
        var groups: [[Int]:[(Int,SIMD3<Float>)]] = [:],zero = 0
        for (i,face) in mesh.faces.enumerated() {
            let cross = simd_cross(face.points[1]-face.points[0],face.points[2]-face.points[0])
            if simd_length_squared(cross) < 1e-12 { zero += 1; continue }
            let key = face.points.map { [$0.x,$0.y,$0.z].map { Int(($0*100_000).rounded()) } }.sorted { $0.lexicographicallyPrecedes($1) }.flatMap { $0 }
            groups[key,default: []].append((i,simd_normalize(cross)))
        }
        var same = 0,opposite = 0,twoSidedOpposite = 0
        for faces in groups.values {
            for i in faces.indices { for j in faces.indices where j > i {
                if simd_dot(faces[i].1,faces[j].1) > 0.99 { same += 1 }
                else {
                    opposite += 1
                    if !mesh.faces[faces[i].0].singleSided || !mesh.faces[faces[j].0].singleSided { twoSidedOpposite += 1 }
                }
            } }
        }
        var result: [String:Any] = ["faces":mesh.faces.count,"zero_area":zero,"same_facing_exact_pairs":same,"opposite_facing_exact_pairs":opposite,
                                   "opposite_pairs_with_two_sided_face":twoSidedOpposite,"single_sided":mesh.faces.filter(\.singleSided).count,"limitations":mesh.limitations]
        result["coplanar_positive_area"] = overlaps(mesh)
        return result
    }

    private func overlaps(_ mesh: SurfaceMesh) -> [String:Any] {
        func cross(_ a: SIMD2<Float>,_ b: SIMD2<Float>) -> Float { a.x*b.y-a.y*b.x }
        func area(_ polygon: [SIMD2<Float>]) -> Float {
            guard polygon.count >= 3 else { return 0 }
            return polygon.indices.reduce(0) { $0+cross(polygon[$1],polygon[($1+1)%polygon.count]) }/2
        }
        func intersection(_ subject: [SIMD2<Float>],_ clip: [SIMD2<Float>]) -> Float {
            var output = subject
            let sign: Float = area(clip) > 0 ? 1 : -1
            for i in clip.indices {
                let a = clip[i],edge = clip[(i+1)%clip.count]-a,input = output
                output = []
                guard var previous = input.last else { return 0 }
                var before = sign*cross(edge,previous-a)
                for point in input {
                    let distance = sign*cross(edge,point-a)
                    if (before >= 0) != (distance >= 0) { output.append(previous+(point-previous)*(before/(before-distance))) }
                    if distance >= 0 { output.append(point) }
                    previous = point; before = distance
                }
            }
            return abs(area(output))
        }
        var planes: [[Int]:[(Int,SIMD3<Float>,[SIMD2<Float>])]] = [:]
        for (index,face) in mesh.faces.enumerated() {
            let cross = simd_cross(face.points[1]-face.points[0],face.points[2]-face.points[0])
            guard simd_length_squared(cross) > 1e-12 else { continue }
            let normal = simd_normalize(cross)
            let n = (0..<3).first(where: { abs(normal[$0]) > 0.0001 }).map { normal[$0] < 0 ? -normal : normal } ?? normal
            let d = simd_dot(n,face.points[0])
            guard face.points.allSatisfy({ abs(simd_dot(n,$0)-d) < 0.00001 }) else { continue }
            let axis = (0..<3).max { abs(n[$0]) < abs(n[$1]) }!,u = (axis+1)%3,v = (axis+2)%3
            let key = [n.x,n.y,n.z,d].map { Int(($0*10_000).rounded()) }
            planes[key,default: []].append((index,normal,face.points.map { SIMD2($0[u],$0[v]) }))
        }
        var same = 0,opposite = 0,examples: [[String:Any]] = []
        for faces in planes.values {
            for i in faces.indices { for j in faces.indices where j > i {
                let overlap = intersection(faces[i].2,faces[j].2)
                guard overlap > 0.000001 else { continue }
                let aligned = simd_dot(faces[i].1,faces[j].1) > 0.99
                if aligned { same += 1 } else { opposite += 1 }
                if examples.count < 16 { examples.append(["faces":[faces[i].0,faces[j].0],"same_facing":aligned,"projected_area":overlap]) }
            } }
        }
        return ["same_facing_pairs":same,"opposite_facing_pairs":opposite,"examples":examples]
    }

    func testCaptureCatalogAndMaterialEvidence() throws {
        let materials = try TestResources.java1211Materials(),catalog = try BlockCatalog.shared.get()
        let native = try JSONSerialization.jsonObject(with: Data(contentsOf: output.appendingPathComponent("vanilla-contracts.json"))) as! [String:Any]
        let contracts = native["blocks"] as! [String:String]
        var rows: [[String:Any]] = [],states = 0
        for (name,definition) in catalog.blocks.sorted(by: { $0.key < $1.key }) {
            states += definition.properties.values.reduce(1) { $0*$1.count }
            let state = BlockState(name: name,properties: definition.defaults),block = RenderBlock(state: state,materials: materials)
            let faces = block.groups.flatMap { $0.choices.flatMap { $0.model.faces } }
            let nativeLayer = contracts["Block{"+name+"}"]?.dropFirst("RenderType[".count).split(separator: ":").first.map(String.init) ?? "unknown"
            let layers = Set(faces.map(\.texture))
            let fractional = layers.filter { layer in
                stride(from: 3,to: materials.textures[Int(layer)].rgba.count,by: 4).contains { (1..<255).contains(materials.textures[Int(layer)].rgba[$0]) }
            }
            rows.append(["block":name,"vanilla_layer":nativeLayer,"structura_kind":block.kind.rawValue,
                         "faces_in_model_choices":faces.count,"translucent_model_faces":faces.filter { $0.translucent || block.kind == .translucent }.count,
                         "double_sided_model_faces":faces.filter(\.doubleSided).count,"overlay_faces":faces.filter(\.overlay).count,
                         "fractional_alpha_textures":fractional.sorted().map { materials.textures[Int($0)].name },
                         "fallback":block.fallback != nil,"object_model":materials.objects?.block(state) != nil])
        }
        var entities: [String:Any] = [:]
        for name in Set(materials.objects!.creatures.keys).union(["end_crystal","boat","chest_boat","wind_charge","trident","evoker_fangs"]).sorted() {
            do { entities[name] = metrics(try SurfaceMesh.build(entity: entity(name),materials: materials)) }
            catch { entities[name] = ["error":error.localizedDescription] }
        }
        var textures: [String:Any] = [:]
        for name in materials.layers.keys.sorted() where name.hasSuffix("_leaves") || ["mangrove_roots","glass","slime_block","honey_block_bottom"].contains(name) {
            let rgba = materials.textures[Int(materials.layers[name]!)].rgba
            let histogram = stride(from: 3,to: rgba.count,by: 4).reduce(into: [String:Int]()) { $0[String(rgba[$1]),default: 0] += 1 }
            textures[name] = histogram
        }
        try save(["blocks":rows,"block_count":rows.count,"state_count":states,"entities":entities,"texture_alpha":textures],"swift-catalog-audit")
        XCTAssertEqual(rows.count,1060); XCTAssertEqual(states,26684)
    }

    private func texture(_ device: any MTLDevice) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,width: 320,height: 240,mipmapped: false)
        descriptor.storageMode = .shared; descriptor.usage = [.renderTarget,.shaderRead]
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    private func pixels(_ texture: any MTLTexture) -> [UInt8] {
        var values = [UInt8](repeating: 0,count: texture.width*texture.height*4)
        texture.getBytes(&values,bytesPerRow: texture.width*4,from: MTLRegionMake2D(0,0,texture.width,texture.height),mipmapLevel: 0)
        return values
    }

    private func image(_ values: [UInt8],_ name: String) throws {
        var rgba = values
        for i in stride(from: 0,to: rgba.count,by: 4) { rgba.swapAt(i,i+2) }
        try ExportImages.png(rgba,width: 320,height: 240).write(to: output.appendingPathComponent(name+".png"))
    }

    private func difference(_ a: [UInt8],_ b: [UInt8]) -> (any: Int,strong: Int) {
        var any = 0,strong = 0
        for i in stride(from: 0,to: a.count,by: 4) {
            let delta = (0..<3).map { abs(Int(a[i+$0])-Int(b[i+$0])) }.max()!
            if delta > 0 { any += 1 }
            if delta > 8 { strong += 1 }
        }
        return (any,strong)
    }

    private func modelPixels(_ mesh: SurfaceMesh,_ direction: SIMD3<Float>,materials: MaterialLibrary,renderer: MetalRenderer,texture: any MTLTexture,revision: UInt64) async throws -> [UInt8] {
        let model = try SelectionModel.build(mesh,materials: materials)
        try await renderer.setModel(model,revision: revision)
        let frame = ModelFrame(texture: texture,eye: model.center+simd_normalize(direction)*model.radius*3.5,center: model.center,aspect: 4/3,animatedTextures: false,animatedEntities: false,time: 0)
        await withCheckedContinuation { (done: CheckedContinuation<Void,Never>) in Task { await renderer.drawModel(frame) { done.resume() } } }
        return pixels(texture)
    }

    func testCaptureOffscreenPermutationEvidence() async throws {
        let materials = try TestResources.java1211Materials(),device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device,materials: materials,openedAt: 0),target = try texture(device)
        var samples: [(String,SurfaceMesh)] = []
        for name in ["end_crystal","breeze","chicken","frog","sheep","slime","pig","bat","villager"] {
            samples.append((name,try SurfaceMesh.build(entity: entity(name),materials: materials)))
        }
        let combinations: [(String,[String])] = [
            ("leaf-single",["oak_leaves"]),("leaf-pair",["oak_leaves","oak_leaves"]),
            ("mixed-leaves",["oak_leaves","birch_leaves"]),("leaf-snow-one",["spruce_leaves","snow[layers=1]"]),
            ("leaf-snow-eight",["spruce_leaves","snow[layers=8]"]),("leaf-slab",["spruce_leaves","stone_slab[type=bottom]"]),
            ("leaf-glass",["oak_leaves","glass"]),("leaf-stained-glass",["oak_leaves","red_stained_glass"]),
            ("slime-pair",["slime_block","slime_block"]),("honey-pair",["honey_block","honey_block"]),
            ("frosted-ice-pair",["frosted_ice","frosted_ice"]),("glass-colors",["red_stained_glass","blue_stained_glass"]),
            ("hanging-sign",["oak_hanging_sign"]),("wall-hanging-sign",["oak_wall_hanging_sign"]),
            ("decorated-pot",["decorated_pot"]),("enchanting-table",["enchanting_table"]),
            ("azalea-stone",["azalea","stone"]),("roots-pair",["mangrove_roots","mangrove_roots"])]
        for (name,ids) in combinations {
            samples.append((name,try SurfaceMesh.build(clipboard(ids),materials: materials)))
        }
        var report: [[String:Any]] = [],revision: UInt64 = 0
        for (name,mesh) in samples {
            let reversed = SurfaceMesh(faces: Array(mesh.faces.reversed()),limitations: mesh.limitations)
            var rows: [[String:Int]] = [],best = -1,bestImages: ([UInt8],[UInt8])?
            for (index,direction) in directions.enumerated() {
                revision += 1
                let a = try await modelPixels(mesh,direction,materials: materials,renderer: renderer,texture: target,revision: revision)
                revision += 1
                let b = try await modelPixels(reversed,direction,materials: materials,renderer: renderer,texture: target,revision: revision)
                let d = difference(a,b)
                rows.append(["direction":index,"different_pixels":d.any,"strongly_different_pixels":d.strong])
                if d.strong > best { best = d.strong; bestImages = (a,b) }
            }
            if let pair = bestImages {
                try image(pair.0,"model-"+name+"-original"); try image(pair.1,"model-"+name+"-reversed")
            }
            var row = metrics(mesh); row["sample"] = name; row["views"] = rows
            let model = try SelectionModel.build(mesh,materials: materials)
            row["opaque_vertices"] = model.opaque.count; row["translucent_vertices"] = model.translucent.count
            report.append(row)
            try save(report,"offscreen-permutation-audit")
        }
        await renderer.finish()
        XCTAssertEqual(samples.count,27)
    }

    func testCaptureWorldPermutationEvidence() async throws {
        let materials = try TestResources.java1211Materials(),device = try XCTUnwrap(MTLCreateSystemDefaultDevice()),target = try texture(device)
        let first = try MetalRenderer(device: device,materials: materials,openedAt: 0),second = try MetalRenderer(device: device,materials: materials,openedAt: 0)
        var rows: [[String:Any]] = []
        let combinations = [("leaf-pair",["oak_leaves","oak_leaves"]),("mixed-leaves",["oak_leaves","birch_leaves"]),
                            ("leaf-glass",["oak_leaves","glass"]),("leaf-stained-glass",["oak_leaves","red_stained_glass"]),
                            ("slime-pair",["slime_block","slime_block"]),("honey-pair",["honey_block","honey_block"]),
                            ("glass-colors",["red_stained_glass","blue_stained_glass"]),("frosted-ice-pair",["frosted_ice","frosted_ice"])]
        for (index,sample) in combinations.enumerated() {
            let (name,ids) = sample,value = try clipboard(ids)
            for crossesChunk in [false,true] {
                let origin = BlockPosition(x: crossesChunk ? 15 : 0,y: 0,z: 0),columns = try ClipboardColumns.build(value,at: origin)
                let packets = columns.values.map { TerrainMesher.build($0,neighbors: columns,materials: materials,merge: false) }
                let reversed = packets.map { packet in
                    TerrainPacket(address: packet.address,opaque: Array(packet.opaque.reversed()),translucent: Array(packet.translucent.reversed()),
                                  minimumY: packet.minimumY,maximumY: packet.maximumY,sourceFingerprint: packet.sourceFingerprint,
                                  approximateStates: packet.approximateStates,overlays: Array(packet.overlays.reversed()))
                }
                let revision = UInt64(index*2+(crossesChunk ? 2 : 1))
                _ = await first.retain(Set(columns.keys),revision: revision); _ = await second.retain(Set(columns.keys),revision: revision)
                _ = try await first.install(packets,documentRevision: revision); _ = try await second.install(reversed,documentRevision: revision)
                let center = SIMD3<Double>(Double(origin.x)+1,0.5,0.5)
                var views: [[String:Int]] = []
                for (view,direction) in directions.enumerated() {
                    let eye = center+SIMD3<Double>(simd_normalize(direction))*5
                    let camera = CameraSnapshot(position: eye,forward: simd_normalize(SIMD3<Float>(center-eye)),aspect: 4/3,inputAt: nil)
                    var frame = DrawableFrame(texture: target,camera: camera); frame.time = 0; frame.view.animatedTextures = false
                    await withCheckedContinuation { (done: CheckedContinuation<Void,Never>) in Task { await first.draw(frame) { _,_ in done.resume() } } }
                    let a = pixels(target)
                    await withCheckedContinuation { (done: CheckedContinuation<Void,Never>) in Task { await second.draw(frame) { _,_ in done.resume() } } }
                    let b = pixels(target),d = difference(a,b)
                    views.append(["direction":view,"different_pixels":d.any,"strongly_different_pixels":d.strong])
                    if view == 0 { try image(a,"world-"+name+(crossesChunk ? "-chunk" : "")+"-original"); try image(b,"world-"+name+(crossesChunk ? "-chunk" : "")+"-reversed") }
                }
                rows.append(["sample":name,"crosses_chunk":crossesChunk,"views":views,"opaque_quads":packets.reduce(0) { $0+$1.opaque.count },"translucent_quads":packets.reduce(0) { $0+$1.translucent.count }])
                try save(rows,"world-permutation-audit")
            }
        }
        await first.finish(); await second.finish()
        XCTAssertEqual(rows.count,16)
    }
}
