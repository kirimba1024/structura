import Foundation
import simd
import CryptoKit

enum NativeExport {
    static func package(_ value: BlockClipboard,materials: MaterialLibrary,to destination: URL,original: URL? = nil,strict: Bool = true) throws {
        let manager = FileManager.default,target = destination.standardizedFileURL.resolvingSymlinksInPath()
        guard !manager.fileExists(atPath: target.path) else { throw WorldError.invalid("Choose a new export folder") }
        let before = try original.flatMap { try DurableFile.digest($0) }
        let mesh = try SurfaceMesh.build(value,materials: materials)
        guard !strict || mesh.limitations.isEmpty else { throw WorldError.invalid("Some models are approximate: \(mesh.limitations.prefix(12).joined(separator: ", ")). Enable approximate export explicitly to continue") }
        let staging = target.deletingLastPathComponent().appendingPathComponent(".structura-artifacts-"+UUID().uuidString)
        try manager.createDirectory(at: staging,withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }
        let used = Set(mesh.faces.map(\.texture)),textures = try ExportImages.textures(materials,used: used)
        for texture in used {
            guard let bytes = textures[texture] else { throw WorldError.invalid("Export texture is unavailable") }
            try DurableFile.write(bytes,to: staging.appendingPathComponent(textureName(texture)))
        }
        try writeOBJ(mesh,to: staging)
        try writeSTL(mesh,to: staging.appendingPathComponent("model.stl"))
        try SceneExport.glb(mesh,textures: textures,to: staging.appendingPathComponent("model.glb"))
        try SceneExport.usda(mesh,to: staging.appendingPathComponent("model.usda"))
        let binaryUSD = try USDConversion.binary(staging.appendingPathComponent("model.usda"),to: staging.appendingPathComponent("model.usdc"))
        if !strict { try DurableFile.write(VOXExport.encode(value,materials: materials),to: staging.appendingPathComponent("model.vox")) }
        let four = try OrthographicRaster.fourViews(mesh,materials: materials)
        try DurableFile.write(ExportImages.png(four.pixels,width: four.width,height: four.height),to: staging.appendingPathComponent("four-views.png"))
        try manager.copyItem(at: staging.appendingPathComponent("four-views.png"),to: staging.appendingPathComponent("renders.png"))
        let projections = try OrthographicRaster.sheet(mesh,materials: materials,views: ["front","back","left","right","top","bottom"],columns: 3)
        try DurableFile.write(ExportImages.png(projections.pixels,width: projections.width,height: projections.height),to: staging.appendingPathComponent("projections.png"))
        for projection in MapProjection.allCases {
            try DurableFile.write(VectorPlanExport.svg(value,materials: materials,projection: projection),to: staging.appendingPathComponent("plan-"+projection.rawValue.lowercased()+".svg"))
        }
        let usd = try Data(contentsOf: staging.appendingPathComponent("model.usda"))
        try USDZArchive.write([("model.usda",usd)]+used.sorted().map { (textureName($0),textures[$0]!) },to: staging.appendingPathComponent("model.usdz"))
        try manager.copyItem(at: staging.appendingPathComponent("model.usdz"),to: staging.appendingPathComponent("structure.usdz"))
        for view in OrthographicRaster.views {
            let image = try OrthographicRaster.render(mesh,materials: materials,view: view)
            try DurableFile.write(WebPExport.encode(image),to: staging.appendingPathComponent(view+".webp"))
            let png = try ExportImages.png(image.pixels,width: image.width,height: image.height)
            try DurableFile.write(png,to: staging.appendingPathComponent(view+".png"))
            let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(image.width)\" height=\"\(image.height)\" viewBox=\"0 0 \(image.width) \(image.height)\"><image width=\"100%\" height=\"100%\" style=\"image-rendering:pixelated\" href=\"data:image/png;base64,\(png.base64EncodedString())\"/></svg>"
            try DurableFile.write(Data(svg.utf8),to: staging.appendingPathComponent(view+".svg"))
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        let report = try SpatialAnalysis.report(value,colors: materials.paletteColors(value.palette))
        try DurableFile.write(encoder.encode(report),to: staging.appendingPathComponent("metrics.json"))
        try DurableFile.write(Data(report.text.utf8),to: staging.appendingPathComponent("metrics.txt"))
        if let original {
            guard before != nil,try DurableFile.digest(original) == before else { throw WorldError.invalid("The original changed while preparing publication") }
            let copy = staging.appendingPathComponent("original."+original.pathExtension.lowercased())
            try manager.copyItem(at: original,to: copy)
            guard try DurableFile.digest(copy) == before else { throw WorldError.invalid("Published original does not match the source bytes") }
            try DurableFile.synchronize(copy)
        }
        let manifest: [String: Any] = ["format":1,"faces":mesh.faces.count,"approximations":mesh.limitations,
            "usdc":binaryUSD ? "System usdcat conversion" : "USDC unavailable; this macOS has no built-in usdcat",
            "originalSHA256":before?.map { String(format: "%02x",$0) }.joined() ?? "",
            "voxelApproximation":strict ? "VOX omitted in strict mode" : "VOX uses opaque colored cubes, reduces palette and omits entities",
            "scope":"Static rendered geometry; STL omits color; view SVG embeds pixels, plan SVG contains vector rectangles; document NBT is carried only by original"]
        try DurableFile.write(JSONSerialization.data(withJSONObject: manifest,options: [.prettyPrinted,.sortedKeys]),to: staging.appendingPathComponent("manifest.json"))
        if let original { guard try DurableFile.digest(original) == before else { throw WorldError.invalid("The original changed before publication") } }
        try manager.moveItem(at: staging,to: target)
        try DurableFile.synchronize(target.deletingLastPathComponent(),directory: true)
    }

    static func textureName(_ id: Int) -> String { id == -1 ? "objects.png" : "texture-\(id).png" }

    private static func writeOBJ(_ mesh: SurfaceMesh,to folder: URL) throws {
        var obj = "mtllib model.mtl\no Structura\n",mtl = "",names: [String: String] = [:]
        for (index,face) in mesh.faces.enumerated() {
            let key = "\(face.texture):\(face.color)"
            let name: String
            if let existing = names[key] { name = existing }
            else {
                name = "m\(names.count)"; names[key] = name
                mtl += "newmtl \(name)\nKd \(face.color.x) \(face.color.y) \(face.color.z)\nd \(face.color.w)\nmap_Kd \(textureName(face.texture))\nmap_d \(textureName(face.texture))\n\n"
            }
            obj += "usemtl \(name)\n"
            for p in face.points { obj += "v \(p.x) \(p.y) \(p.z)\n" }
            for uv in face.uv { obj += "vt \(uv.x) \(1-uv.y)\n" }
            let ids = (1...4).map { index*4+$0 }
            obj += "f "+ids.map { "\($0)/\($0)" }.joined(separator: " ")+"\n"
        }
        try DurableFile.write(Data(obj.utf8),to: folder.appendingPathComponent("model.obj"))
        try DurableFile.write(Data(mtl.utf8),to: folder.appendingPathComponent("model.mtl"))
    }

    private static func writeSTL(_ mesh: SurfaceMesh,to file: URL) throws {
        var data = Data(repeating: 0,count: 80)
        append(UInt32(mesh.faces.count*2),to: &data)
        for face in mesh.faces { for triangle in [[0,1,2],[0,2,3]] {
            let a = face.points[triangle[0]],b = face.points[triangle[1]],c = face.points[triangle[2]],cross = simd_cross(b-a,c-a)
            let normal = simd_length_squared(cross) > 0 ? simd_normalize(cross) : SIMD3<Float>.zero
            for p in [normal,a,b,c] { for axis in 0..<3 { append(p[axis].bitPattern,to: &data) } }
            data.append(contentsOf: [0,0])
        } }
        try DurableFile.write(data,to: file)
    }

    static func append<T: FixedWidthInteger>(_ n: T,to data: inout Data) {
        var value = n.littleEndian
        withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
    }
}
