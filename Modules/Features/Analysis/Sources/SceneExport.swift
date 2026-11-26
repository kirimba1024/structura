import Assets
import FileIO
import Foundation
import Meshing
import Voxel
import WorldModel
import simd

package enum SceneExport {
    package static func usdaColor(_ face: SurfaceFace) -> SIMD4<Float>? {
        let first = face.color(at: 0)
        return (1..<4).allSatisfy { face.color(at: $0) == first } ? first : nil
    }

    package static func glbVertexBytes(_ faces: Int, limit: Int) throws -> Int {
        let limit = min(limit, USDZArchive.limit)
        guard limit >= 32, faces >= 0, faces <= (limit - 32) / 288 else { throw ExportTooLarge(format: "GLB", limit: limit) }
        return faces * 288
    }

    package static func glb(_ mesh: SurfaceMesh, textures: [Int: Data], to file: URL, limit: Int = USDZArchive.limit) throws {
        let limit = min(limit, USDZArchive.limit)
        let vertexBytes = try glbVertexBytes(mesh.faces.count, limit: limit)
        var remaining = limit - 32 - vertexBytes
        var bytes = Data()
        var views: [[String: Any]] = []
        var accessors: [[String: Any]] = []
        var images: [[String: Any]] = []
        var imageIDs: [Int: Int] = [:]
        var materials: [[String: Any]] = []
        var primitives: [[String: Any]] = []
        func appendView(_ data: Data, target: Int? = nil, stride: Int? = nil) -> Int {
            while bytes.count % 4 != 0 { bytes.append(0) }
            var view: [String: Any] = ["buffer": 0, "byteOffset": bytes.count, "byteLength": data.count]
            if let target { view["target"] = target }
            if let stride { view["byteStride"] = stride }
            views.append(view)
            bytes.append(data)
            return views.count - 1
        }
        for texture in Set(mesh.faces.map(\.texture)).sorted() {
            guard let data = textures[texture] else { throw WorldError.invalid("GLB texture is missing") }
            let padding = (4 - data.count % 4) % 4
            guard data.count <= remaining, padding <= remaining - data.count else { throw ExportTooLarge(format: "GLB", limit: limit) }
            remaining -= data.count + padding
            imageIDs[texture] = images.count
            images.append(["bufferView": appendView(data), "mimeType": "image/png"])
        }
        let groups = Dictionary(grouping: mesh.faces) { "\(String(format: "%03d",$0.layer)):\($0.overlay):\($0.texture):\($0.material.flags)" }
        for key in groups.keys.sorted() {
            let faces = groups[key]!
            let first = faces[0]
            var vertices = Data()
            var minimum = SIMD3<Float>(repeating: .infinity)
            var maximum = SIMD3<Float>(repeating: -.infinity)
            for face in faces {
                let cross = simd_cross(face.points[1] - face.points[0], face.points[2] - face.points[0])
                let normal = simd_length_squared(cross) > 0 ? simd_normalize(cross) : SIMD3<Float>(0, 1, 0)
                for i in [0, 1, 2, 0, 2, 3] {
                    let p = face.points[i]
                    let uv = face.uv[i]
                    let color = face.color(at: i)
                    minimum = simd_min(minimum, p)
                    maximum = simd_max(maximum, p)
                    for n in [p.x, p.y, p.z, normal.x, normal.y, normal.z, uv.x, uv.y, color.x, color.y, color.z, color.w] {
                        vertices.appendLittleEndian(n.bitPattern)
                    }
                }
            }
            let view = appendView(vertices, target: 34962, stride: 48)
            let base = accessors.count
            let count = faces.count * 6
            accessors.append([
                "bufferView": view, "byteOffset": 0, "componentType": 5126, "count": count, "type": "VEC3",
                "min": [minimum.x, minimum.y, minimum.z], "max": [maximum.x, maximum.y, maximum.z],
            ])
            for (offset, type) in [(12, "VEC3"), (24, "VEC2"), (32, "VEC4")] {
                accessors.append(["bufferView": view, "byteOffset": offset, "componentType": 5126, "count": count, "type": type])
            }
            let alphaMode = first.material.alpha == .opaque ? "OPAQUE" : first.material.alpha == .blend ? "BLEND" : "MASK"
            var material: [String: Any] = [
                "doubleSided": !first.singleSided, "alphaMode": alphaMode,
                "extras": ["structuraLayer": Int(first.layer), "structuraOverlay": first.overlay, "structuraSurfaceFlags": first.material.flags],
                "pbrMetallicRoughness": [
                    "baseColorTexture": ["index": imageIDs[first.texture]! * 2 + (first.material.mipmapped ? 1 : 0)], "metallicFactor": 0, "roughnessFactor": 1,
                ],
            ]
            if first.material.alpha == .cutout { material["alphaCutoff"] = first.alphaCutoff }
            if first.material.emissive || !first.material.shaded { material["extensions"] = ["KHR_materials_unlit": [:] as [String: Any]] }
            materials.append(material)
            primitives.append([
                "attributes": ["POSITION": base, "NORMAL": base + 1, "TEXCOORD_0": base + 2, "COLOR_0": base + 3], "mode": 4, "material": materials.count - 1,
            ])
        }
        guard !primitives.isEmpty else { throw WorldError.invalid("There is no visible geometry to export") }
        while bytes.count % 4 != 0 { bytes.append(0) }
        var root: [String: Any] = [
            "asset": ["version": "2.0", "generator": "Structura Swift + Metal"], "scene": 0, "scenes": [["nodes": [0]]], "nodes": [["mesh": 0]],
            "meshes": [["primitives": primitives]], "buffers": [["byteLength": bytes.count]], "bufferViews": views, "accessors": accessors, "images": images,
            "textures": images.indices.flatMap { [["source": $0, "sampler": 0], ["source": $0, "sampler": 1]] },
            "samplers": [
                ["magFilter": 9728, "minFilter": 9728, "wrapS": 10497, "wrapT": 10497], ["magFilter": 9728, "minFilter": 9986, "wrapS": 10497, "wrapT": 10497],
            ], "materials": materials,
        ]
        if mesh.faces.contains(where: { $0.material.emissive || !$0.material.shaded }) { root["extensionsUsed"] = ["KHR_materials_unlit"] }
        var json = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
        while json.count % 4 != 0 { json.append(32) }
        guard json.count <= limit - 28, bytes.count <= limit - 28 - json.count else { throw ExportTooLarge(format: "GLB", limit: limit) }
        var result = Data()
        for n: UInt32 in [0x4654_6c67, 2, UInt32(28 + json.count + bytes.count), UInt32(json.count), 0x4e4f_534a] { result.appendLittleEndian(n) }
        result.append(json)
        result.appendLittleEndian(UInt32(bytes.count))
        result.appendLittleEndian(UInt32(0x004e_4942))
        result.append(bytes)
        try DurableFile.write(result, to: file)
    }

    package static func usda(_ mesh: SurfaceMesh, to file: URL, limit: Int = USDZArchive.limit) throws {
        let usda = try ExportFile(file, limit: min(limit, USDZArchive.limit), format: "USDZ")
        let groups = Dictionary(grouping: mesh.faces) {
            "\(String(format: "%03d",$0.layer)):\($0.overlay):\($0.texture):\(usdaColor($0) ?? $0.color):\($0.material.flags)"
        }
        try usda.write("#usda 1.0\n(\n    defaultPrim = \"Structura\"\n    upAxis = \"Y\"\n    metersPerUnit = 1\n)\ndef Xform \"Structura\" {\n")
        func list<T>(_ values: some Sequence<T>, _ text: (T) -> String) throws {
            var line = ""
            var first = true
            for value in values {
                line += (first ? "" : ", ") + text(value)
                first = false
                if line.utf8.count >= 1 << 16 {
                    try usda.write(line)
                    line = ""
                }
            }
            try usda.write(line)
        }
        for (index, key) in groups.keys.sorted().enumerated() {
            let faces = groups[key]!
            let first = faces[0]
            let color = usdaColor(first) ?? first.color
            let name = "Material\(index)"
            try usda.write(
                "    def Mesh \"Mesh\(index)\" (prepend apiSchemas = [\"MaterialBindingAPI\"]) {\n        uniform token subdivisionScheme = \"none\"\n        bool doubleSided = \(!first.singleSided)\n        custom int structuraLayer = \(first.layer)\n        custom bool structuraOverlay = \(first.overlay)\n        point3f[] points = ["
            )
            try list(faces.lazy.flatMap(\.points)) { "(\($0.x), \($0.y), \($0.z))" }
            try usda.write("]\n        int[] faceVertexCounts = [")
            try list(0..<faces.count) { _ in "4" }
            try usda.write("]\n        int[] faceVertexIndices = [")
            try list(0..<(faces.count * 4)) { String($0) }
            try usda.write("]\n        texCoord2f[] primvars:st = [")
            try list(faces.lazy.flatMap(\.uv)) { "(\($0.x), \(1-$0.y))" }
            try usda.write(
                """
                ] (interpolation = "faceVarying")
                        rel material:binding = </Structura/\(name)>
                    }
                    def Material "\(name)" {
                        token outputs:surface.connect = </Structura/\(name)/Surface.outputs:surface>
                        def Shader "Surface" {
                            uniform token info:id = "UsdPreviewSurface"
                            \(first.material.emissive || !first.material.shaded ? "color3f inputs:diffuseColor = (0, 0, 0)\n                        color3f inputs:emissiveColor.connect = </Structura/\(name)/Texture.outputs:rgb>" : "color3f inputs:diffuseColor.connect = </Structura/\(name)/Texture.outputs:rgb>")
                            \(first.material.alpha == .opaque ? "float inputs:opacity = 1" : "float inputs:opacity.connect = </Structura/\(name)/Texture.outputs:a>")
                            float inputs:opacityThreshold = \(first.material.alpha == .cutout ? first.alphaCutoff : 0)
                            float inputs:roughness = 1
                            token outputs:surface
                        }
                        def Shader "Texture" {
                            uniform token info:id = "UsdUVTexture"
                            asset inputs:file = @\(ModelExport.textureName(first.texture))@
                            token inputs:sourceColorSpace = "sRGB"
                            float2 inputs:st.connect = </Structura/\(name)/UV.outputs:result>
                            token inputs:wrapS = "repeat"
                            token inputs:wrapT = "repeat"
                            custom bool structuraMipmapped = \(first.material.mipmapped)
                            float4 inputs:scale = (\(color.x), \(color.y), \(color.z), \(color.w))
                            float3 outputs:rgb
                            float outputs:a
                        }
                        def Shader "UV" {
                            uniform token info:id = "UsdPrimvarReader_float2"
                            string inputs:varname = "st"
                            float2 outputs:result
                        }
                    }

                """)
        }
        try usda.write("}\n")
        try usda.close()
    }
}
