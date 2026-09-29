import Foundation
import simd

enum SceneExport {
    static func glb(_ mesh: SurfaceMesh,textures: [Int: Data],to file: URL) throws {
        var bytes = Data(),views: [[String: Any]] = [],accessors: [[String: Any]] = []
        var images: [[String: Any]] = [],imageIDs: [Int: Int] = [:],materials: [[String: Any]] = [],primitives: [[String: Any]] = []
        func appendView(_ data: Data,target: Int? = nil,stride: Int? = nil) -> Int {
            while bytes.count%4 != 0 { bytes.append(0) }
            var view: [String: Any] = ["buffer":0,"byteOffset":bytes.count,"byteLength":data.count]
            if let target { view["target"] = target }
            if let stride { view["byteStride"] = stride }
            views.append(view); bytes.append(data); return views.count-1
        }
        for texture in Set(mesh.faces.map(\.texture)).sorted() {
            guard let data = textures[texture] else { throw WorldError.invalid("GLB texture is missing") }
            imageIDs[texture] = images.count
            images.append(["bufferView":appendView(data),"mimeType":"image/png"])
        }
        let groups = Dictionary(grouping: mesh.faces) { "\($0.texture):\($0.color.w < 1)" }
        for key in groups.keys.sorted() {
            let faces = groups[key]!,first = faces[0]
            guard bytes.count+faces.count*288 < USDZArchive.limit else { throw ExportTooLarge(format: "GLB",limit: USDZArchive.limit) }
            var vertices = Data(),minimum = SIMD3<Float>(repeating: .infinity),maximum = SIMD3<Float>(repeating: -.infinity)
            for face in faces {
                let cross = simd_cross(face.points[1]-face.points[0],face.points[2]-face.points[0])
                let normal = simd_length_squared(cross) > 0 ? simd_normalize(cross) : SIMD3<Float>(0,1,0)
                for i in [0,1,2,0,2,3] {
                    let p = face.points[i],uv = face.uv[i],color = face.color(at: i)
                    minimum = simd_min(minimum,p); maximum = simd_max(maximum,p)
                    for n in [p.x,p.y,p.z,normal.x,normal.y,normal.z,uv.x,uv.y,color.x,color.y,color.z,color.w] {
                        NativeExport.append(n.bitPattern,to: &vertices)
                    }
                }
            }
            let view = appendView(vertices,target: 34962,stride: 48),base = accessors.count,count = faces.count*6
            accessors.append(["bufferView":view,"byteOffset":0,"componentType":5126,"count":count,"type":"VEC3",
                "min":[minimum.x,minimum.y,minimum.z],"max":[maximum.x,maximum.y,maximum.z]])
            for (offset,type) in [(12,"VEC3"),(24,"VEC2"),(32,"VEC4")] { accessors.append(["bufferView":view,"byteOffset":offset,"componentType":5126,"count":count,"type":type]) }
            var material: [String: Any] = ["doubleSided":true,"alphaMode":first.color.w < 1 ? "BLEND" : "MASK",
                "pbrMetallicRoughness":["baseColorTexture":["index":imageIDs[first.texture]!],"metallicFactor":0,"roughnessFactor":1]]
            if first.color.w >= 1 { material["alphaCutoff"] = 0.5 }
            materials.append(material)
            primitives.append(["attributes":["POSITION":base,"NORMAL":base+1,"TEXCOORD_0":base+2,"COLOR_0":base+3],"mode":4,"material":materials.count-1])
        }
        guard !primitives.isEmpty else { throw WorldError.invalid("There is no visible geometry to export") }
        while bytes.count%4 != 0 { bytes.append(0) }
        let root: [String: Any] = ["asset":["version":"2.0","generator":"Structura Swift + Metal"],"scene":0,"scenes":[["nodes":[0]]],"nodes":[["mesh":0]],
            "meshes":[["primitives":primitives]],"buffers":[["byteLength":bytes.count]],"bufferViews":views,"accessors":accessors,"images":images,
            "textures":images.indices.map { ["source":$0,"sampler":0] },"samplers":[["magFilter":9728,"minFilter":9728,"wrapS":10497,"wrapT":10497]],"materials":materials]
        var json = try JSONSerialization.data(withJSONObject: root,options: [.sortedKeys])
        while json.count%4 != 0 { json.append(32) }
        guard bytes.count+json.count < USDZArchive.limit else { throw ExportTooLarge(format: "GLB",limit: USDZArchive.limit) }
        var result = Data()
        for n: UInt32 in [0x46546c67,2,UInt32(28+json.count+bytes.count),UInt32(json.count),0x4e4f534a] { NativeExport.append(n,to: &result) }
        result.append(json); NativeExport.append(UInt32(bytes.count),to: &result); NativeExport.append(UInt32(0x004e4942),to: &result); result.append(bytes)
        try DurableFile.write(result,to: file)
        var external = root
        external["buffers"] = [["byteLength":bytes.count,"uri":"model.bin"]]
        try DurableFile.write(bytes,to: file.deletingLastPathComponent().appendingPathComponent("model.bin"))
        try DurableFile.write(JSONSerialization.data(withJSONObject: external,options: [.sortedKeys]),to: file.deletingPathExtension().appendingPathExtension("gltf"))
    }

    static func usda(_ mesh: SurfaceMesh,to file: URL) throws {
        let groups = Dictionary(grouping: mesh.faces) { "\($0.texture):\($0.color)" }
        let usda = try ExportFile(file)
        try usda.write("#usda 1.0\n(\n    defaultPrim = \"Structura\"\n    upAxis = \"Y\"\n    metersPerUnit = 1\n)\ndef Xform \"Structura\" {\n")
        func list<T>(_ values: some Sequence<T>,_ text: (T) -> String) throws {
            var line = "",first = true
            for value in values {
                line += (first ? "" : ", ")+text(value); first = false
                if line.utf8.count >= 1 << 16 { try usda.write(line); line = "" }
            }
            try usda.write(line)
        }
        for (index,key) in groups.keys.sorted().enumerated() {
            let faces = groups[key]!,first = faces[0],name = "Material\(index)"
            try usda.write("    def Mesh \"Mesh\(index)\" (prepend apiSchemas = [\"MaterialBindingAPI\"]) {\n        uniform token subdivisionScheme = \"none\"\n        bool doubleSided = true\n        point3f[] points = [")
            try list(faces.lazy.flatMap(\.points)) { "(\($0.x), \($0.y), \($0.z))" }
            try usda.write("]\n        int[] faceVertexCounts = [")
            try list(0..<faces.count) { _ in "4" }
            try usda.write("]\n        int[] faceVertexIndices = [")
            try list(0..<(faces.count*4)) { String($0) }
            try usda.write("]\n        texCoord2f[] primvars:st = [")
            try list(faces.lazy.flatMap(\.uv)) { "(\($0.x), \(1-$0.y))" }
            try usda.write("] (interpolation = \"faceVarying\")\n        float4[] primvars:tint = [")
            try list(faces.lazy.flatMap { face in (0..<4).map { face.color(at: $0) } }) { "(\($0.x), \($0.y), \($0.z), \($0.w))" }
            try usda.write("""
            ] (interpolation = "faceVarying")
                    rel material:binding = </Structura/\(name)>
                }
                def Material "\(name)" {
                    token outputs:surface.connect = </Structura/\(name)/Surface.outputs:surface>
                    def Shader "Surface" {
                        uniform token info:id = "UsdPreviewSurface"
                        color3f inputs:diffuseColor.connect = </Structura/\(name)/Texture.outputs:rgb>
                        float inputs:opacity.connect = </Structura/\(name)/Texture.outputs:a>
                        float inputs:opacityThreshold = \(first.color.w < 1 ? 0 : 0.5)
                        float inputs:roughness = 1
                        token outputs:surface
                    }
                    def Shader "Texture" {
                        uniform token info:id = "UsdUVTexture"
                        asset inputs:file = @\(NativeExport.textureName(first.texture))@
                        token inputs:sourceColorSpace = "sRGB"
                        float2 inputs:st.connect = </Structura/\(name)/UV.outputs:result>
                        token inputs:wrapS = "repeat"
                        token inputs:wrapT = "repeat"
                        float4 inputs:scale.connect = </Structura/\(name)/Tint.outputs:result>
                        float3 outputs:rgb
                        float outputs:a
                    }
                    def Shader "UV" {
                        uniform token info:id = "UsdPrimvarReader_float2"
                        string inputs:varname = "st"
                        float2 outputs:result
                    }
                    def Shader "Tint" {
                        uniform token info:id = "UsdPrimvarReader_float4"
                        string inputs:varname = "tint"
                        float4 outputs:result
                    }
                }

            """)
        }
        try usda.write("}\n")
        try usda.close()
    }
}
