import Assets
import Foundation
import WorldModel
import simd

package enum ItemGUIRaster {
    package static func image(_ id: String, materials: MaterialLibrary, special: SurfaceMesh? = nil) throws -> RasterImage? {
        guard let objects = materials.objects, let models = objects.itemVisuals[id], !models.isEmpty else { return nil }
        var images: [RasterImage] = []
        for model in models {
            try Task.checkCancellation()
            if !model.layers.isEmpty, model.elements.isEmpty, model.transform == ItemGUITransform(), model.frontLight {
                let layers = model.layers.enumerated().compactMap { index, name -> RasterImage? in
                    guard let icon = objects.atlas.icon(name) else { return nil }
                    let tint = color(model, index: index, id: id, materials: materials)
                    var pixels = icon.pixels
                    for i in stride(from: 0, to: pixels.count, by: 4) {
                        for c in 0..<3 { pixels[i + c] = UInt8(clamping: Int((Float(pixels[i + c]) * pow(tint[c], 1 / 2.2)).rounded())) }
                    }
                    return RasterImage(width: icon.width, height: icon.height, pixels: pixels)
                }
                if let image = composite(layers) { images.append(image) }
                continue
            }
            var faces: [SurfaceFace] = []
            for (index, name) in model.layers.enumerated() {
                let uv = [SIMD2<Float>(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)].map { objects.atlas.uv($0, texture: name, normalized: true) }
                var tint = color(model, index: index, id: id, materials: materials)
                if !model.frontLight {
                    let light = pow(illumination(model.transform.rotate(SIMD3(0, 0, 1))), 2.2)
                    tint.x *= light
                    tint.y *= light
                    tint.z *= light
                }
                var face = SurfaceFace(
                    points: [SIMD3(0, 0, 0.5), SIMD3(1, 0, 0.5), SIMD3(1, 1, 0.5), SIMD3(0, 1, 0.5)], uv: uv, texture: -1, color: tint,
                    material: .init(alpha: .blend, cutoff: 0.1))
                face.overlay = index > 0
                faces.append(face)
            }
            for element in model.elements {
                guard element.from.count == 3, element.to.count == 3, (element.from + element.to).allSatisfy({ $0.isFinite && abs($0) <= 64 }) else {
                    throw WorldError.invalid("Invalid item model bounds")
                }
                let lo = SIMD3(element.from[0], element.from[1], element.from[2])
                let hi = SIMD3(element.to[0], element.to[1], element.to[2])
                for (side, name) in ModelGeometry.names.enumerated() {
                    guard let face = element.faces[name], let texture = model.textures[face.texture] else { continue }
                    var points = ModelGeometry.points(side, lo: lo, hi: hi)
                    if let rotation = element.rotation { points = points.map { rotation.rotate(($0 - rotation.origin) * rotation.scale) + rotation.origin } }
                    points = points.map { $0 / 16 }
                    let uv = face.uv ?? ModelGeometry.defaultUV(side, lo: lo, hi: hi)
                    guard uv.count == 4, uv.allSatisfy(\.isFinite), [0, 90, 180, 270].contains(face.rotation ?? 0) else {
                        throw WorldError.invalid("Invalid item face UV")
                    }
                    let corners = [SIMD2(uv[0], uv[3]), SIMD2(uv[2], uv[3]), SIMD2(uv[2], uv[1]), SIMD2(uv[0], uv[1])]
                    let turn = (face.rotation ?? 0) / 90
                    let mapped = (0..<4).map { objects.atlas.uv(corners[($0 + turn) % 4] / 16, texture: texture, normalized: true) }
                    var tint = color(model, index: face.tintindex ?? -1, id: id, materials: materials)
                    if !model.frontLight, element.shade != false {
                        let transformed = points.map { model.transform.apply($0) }
                        let cross = simd_cross(transformed[1] - transformed[0], transformed[2] - transformed[0])
                        guard simd_length_squared(cross) > 0.000001 else { continue }
                        let normal = simd_normalize(cross)
                        let light = illumination(normal)
                        tint.x *= pow(light, 2.2)
                        tint.y *= pow(light, 2.2)
                        tint.z *= pow(light, 2.2)
                    }
                    var ready = SurfaceFace(points: points, uv: mapped, texture: -1, color: tint, material: .init(alpha: .blend, cutoff: 0.1))
                    ready.singleSided = true
                    faces.append(ready)
                }
            }
            if faces.isEmpty, model.special, let special { faces = special.faces }
            if !faces.isEmpty {
                images.append(try OrthographicRaster.itemGUI(SurfaceMesh(faces: faces, limitations: []), materials: materials, transform: model.transform))
            }
        }
        return composite(images)
    }

    private static func illumination(_ normal: SIMD3<Float>) -> Float {
        let first = simd_normalize(SIMD3<Float>(0.2, 1, -0.7))
        let second = simd_normalize(SIMD3<Float>(-0.2, 1, 0.7))
        let light = max(0, simd_dot(normal, first)) + max(0, simd_dot(normal, second))
        return min(1, light * 0.6 + 0.4)
    }

    private static func color(_ model: ItemVisualModel, index: Int, id: String, materials: MaterialLibrary) -> SIMD4<Float> {
        guard index >= 0 else { return SIMD4(repeating: 1) }
        if model.tints.indices.contains(index) {
            let tint = model.tints[index]
            return SIMD4(pow(Float((tint >> 16) & 255) / 255, 2.2), pow(Float((tint >> 8) & 255) / 255, 2.2), pow(Float(tint & 255) / 255, 2.2), 1)
        }
        let tint = materials.material(BlockState(name: id, properties: [:])).tint
        return SIMD4(Float(tint & 255) / 255, Float((tint >> 8) & 255) / 255, Float((tint >> 16) & 255) / 255, 1)
    }

    private static func composite(_ images: [RasterImage]) -> RasterImage? {
        guard let first = images.first else { return nil }
        if images.count == 1 { return first }
        let width = images.map(\.width).max()!
        let height = images.map(\.height).max()!
        guard width > 0, height > 0, width <= 256, height <= 256 else { return nil }
        var result = [UInt8](repeating: 0, count: width * height * 4)
        for image in images {
            for y in 0..<height {
                for x in 0..<width {
                    let source = (x * image.width / width + y * image.height / height * image.width) * 4
                    let target = (x + y * width) * 4
                    let alpha = Float(image.pixels[source + 3]) / 255
                    let old = Float(result[target + 3]) / 255
                    let total = alpha + old * (1 - alpha)
                    for c in 0..<3 {
                        result[target + c] =
                            total > 0
                            ? UInt8(
                                clamping: Int(((Float(image.pixels[source + c]) * alpha + Float(result[target + c]) * old * (1 - alpha)) / total).rounded()))
                            : 0
                    }
                    result[target + 3] = UInt8(clamping: Int((total * 255).rounded()))
                }
            }
        }
        return RasterImage(width: width, height: height, pixels: result)
    }
}
