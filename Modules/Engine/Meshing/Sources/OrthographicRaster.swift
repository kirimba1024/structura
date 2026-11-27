import Assets
import Foundation
import RenderStyle
import Voxel
import WorldModel
import simd

package struct RasterImage: Sendable {
    package let width: Int
    package let height: Int
    package let pixels: [UInt8]
    package init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }
}

package enum RasterColor {
    package static func linear(_ byte: UInt8) -> Float {
        let value = Float(byte) / 255
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    package static func encoded(_ value: Float) -> UInt8 {
        let value = value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
        return UInt8(min(255, max(0, (value * 255).rounded())))
    }
}

package enum OrthographicRaster {
    package static func tile(_ mesh: SurfaceMesh, materials: MaterialLibrary, projection: OrthographicProjection, side: Int) throws -> RasterImage {
        guard (1...64).contains(side) else { throw WorldError.invalid("Invalid map tile size") }
        return try raster(mesh, materials: materials, width: side, height: side) { p in
            let x = p[projection.horizontalAxis]
            let y = p[projection.verticalAxis]
            let z = p[projection.depthAxis]
            return SIMD3(
                (projection.reverseHorizontal ? 1 - x : x) * Float(side),
                (projection.reverseVertical ? 1 - y : y) * Float(side), projection.reverseDepth ? -z : z)
        }
    }

    package static func thumbnail(_ mesh: SurfaceMesh, materials: MaterialLibrary, side: Int = 128, yaw: Float? = nil, fit: Bool = false) throws -> RasterImage
    {
        guard (16...256).contains(side) else { throw WorldError.invalid("Invalid thumbnail size") }
        let forward = yaw.map { simd_normalize(SIMD3<Float>(-sin($0), -0.55, -cos($0))) } ?? simd_normalize(SIMD3<Float>(-0.6, -0.55, -0.8))
        let mesh = SurfaceMesh(
            faces: mesh.faces.map { face in
                guard let motion = face.motion, motion.billboard != nil else { return face }
                let transform = EntityMotion.sample(motion, at: 0, forward: forward)
                var changed = SurfaceFace(
                    points: face.points.map(transform.point), uv: Array(face.uv), texture: face.texture,
                    color: face.color, ambient: face.ambient.map { [$0.x, $0.y, $0.z, $0.w] }, material: face.material)
                changed.overlay = face.overlay
                changed.layer = face.layer
                return changed
            }, limitations: mesh.limitations)
        let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        let up = simd_cross(right, forward)
        func rotate(_ p: SIMD3<Float>) -> SIMD3<Float> { SIMD3(simd_dot(p, right), -simd_dot(p, up), simd_dot(p, forward)) }
        let origin = mesh.bounds.map { ($0.lower + $0.upper) / 2 } ?? .zero
        var lower = SIMD3<Float>(repeating: .infinity)
        var upper = SIMD3<Float>(repeating: -.infinity)
        var radial: Float = 0
        var vertical: Float = 0
        for face in mesh.faces {
            for p in face.points {
                let rotated = rotate(p)
                let local = p - origin
                lower = min(lower, rotated)
                upper = max(upper, rotated)
                radial = max(radial, length(SIMD2(local.x, local.z)))
                vertical = max(vertical, abs(local.y))
            }
        }
        if mesh.faces.isEmpty {
            lower = .zero
            upper = .zero
        }
        let stable = yaw != nil && !fit
        let center = stable ? rotate(origin) : (lower + upper) / 2
        let diameter = stable ? 2 * max(radial, vertical * abs(up.y) + radial * length(SIMD2(up.x, up.z))) : max(upper.x - lower.x, upper.y - lower.y)
        let scale = Float(side - 12) / max(0.01, diameter)
        return try raster(mesh, materials: materials, width: side, height: side) { p in
            let point = rotate(p) - center
            return SIMD3(point.x * scale + Float(side) / 2, point.y * scale + Float(side) / 2, point.z)
        }
    }

    package static func fitted(_ images: [RasterImage], padding: Int = 4) -> [RasterImage] {
        guard let first = images.first, images.allSatisfy({ $0.width == first.width && $0.height == first.height }) else { return images }
        var minX = first.width
        var minY = first.height
        var maxX = -1
        var maxY = -1
        for image in images {
            for y in 0..<image.height {
                for x in 0..<image.width where image.pixels[(x + y * image.width) * 4 + 3] > 0 {
                    minX = min(minX, x)
                    minY = min(minY, y)
                    maxX = max(maxX, x)
                    maxY = max(maxY, y)
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return [] }
        minX = max(0, minX - padding)
        minY = max(0, minY - padding)
        maxX = min(first.width - 1, maxX + padding)
        maxY = min(first.height - 1, maxY + padding)
        let width = maxX - minX + 1
        let height = maxY - minY + 1
        guard width != first.width || height != first.height else { return images }
        return images.map { image in
            var pixels: [UInt8] = []
            pixels.reserveCapacity(width * height * 4)
            for y in minY...maxY { pixels.append(contentsOf: image.pixels[((minX + y * image.width) * 4)..<((maxX + 1 + y * image.width) * 4)]) }
            return RasterImage(width: width, height: height, pixels: pixels)
        }
    }

    package static func itemGUI(_ mesh: SurfaceMesh, materials: MaterialLibrary, transform: ItemGUITransform, side: Int = 32) throws -> RasterImage {
        guard (16...128).contains(side) else { throw WorldError.invalid("Invalid item icon size") }
        return try raster(mesh, materials: materials, width: side, height: side) { point in
            let p = transform.apply(point)
            return SIMD3((p.x + 0.5) * Float(side), (0.5 - p.y) * Float(side), -p.z)
        }
    }

    package static func raster(_ mesh: SurfaceMesh, materials: MaterialLibrary, width: Int, height: Int, project: (SIMD3<Float>) -> SIMD3<Float>) throws
        -> RasterImage
    {
        guard (1...4096).contains(width), (1...4096).contains(height) else { throw WorldError.invalid("Invalid raster image size") }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        var depth = [Float](repeating: .infinity, count: width * height)
        var mipmaps: [Int: [[UInt8]]] = [:]
        let origin = project(.zero)
        let x = project(SIMD3(1, 0, 0)) - origin
        let y = project(SIMD3(0, 1, 0)) - origin
        let z = project(SIMD3(0, 0, 1)) - origin
        let winding: Float = simd_dot(simd_cross(x, y), z) < 0 ? -1 : 1
        let ordered = mesh.faces.sorted {
            if ($0.material.alpha == .blend) != ($1.material.alpha == .blend) { return $0.material.alpha != .blend }
            if $0.layer != $1.layer { return $0.layer < $1.layer }
            if $0.overlay != $1.overlay { return !$0.overlay }
            let leftDepth = project($0.points.reduce(.zero, +) / 4).z
            let rightDepth = project($1.points.reduce(.zero, +) / 4).z
            if leftDepth != rightDepth { return leftDepth > rightDepth }
            func backFacing(_ face: SurfaceFace) -> Bool {
                let a = project(face.points[0])
                let b = project(face.points[1])
                let c = project(face.points[2])
                return ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) * winding >= 0
            }
            return backFacing($0) && !backFacing($1)
        }
        for (number, face) in ordered.enumerated() {
            if number % 256 == 0 { try Task.checkCancellation() }
            let strictDepth = face.material.alpha == .blend && !face.overlay && face.layer == 0
            let projected = face.points.map(project)
            guard projected.allSatisfy({ point in (0..<3).allSatisfy { point[$0].isFinite } }),
                face.uv.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
                (0...1).contains(face.color.w),
                (0..<4).allSatisfy({ corner in (0..<4).allSatisfy { face.color(at: corner)[$0].isFinite } })
            else {
                throw WorldError.invalid("Invalid projection geometry or color")
            }
            let texture: [UInt8]
            let tw: Int
            let th: Int
            if face.texture == -1, let atlas = materials.objects?.atlas {
                texture = atlas.pixels
                tw = atlas.width
                th = atlas.height
            } else {
                guard materials.textures.indices.contains(face.texture) else { throw WorldError.invalid("Projection texture is missing") }
                texture = materials.textures[face.texture].rgba
                tw = 16
                th = 16
            }
            guard tw > 0, th > 0, tw <= Int.max / 4 / th, texture.count == tw * th * 4 else {
                throw WorldError.invalid("Invalid projection texture dimensions")
            }
            let levels: [[UInt8]]
            if face.material.mipmapped, face.texture >= 0 {
                let coverage = face.material.alpha == .cutout
                let key = face.texture * 2 + (coverage ? 1 : 0)
                if mipmaps[key] == nil { mipmaps[key] = TextureMipmaps.build(texture, preserveCoverage: coverage) }
                levels = mipmaps[key]!
            } else {
                levels = [texture]
            }
            func sample(_ uv: SIMD2<Float>, level: Int) -> SIMD4<Float> {
                let w = tw >> level
                let h = th >> level
                let x = min(w - 1, max(0, Int(floor((uv.x - floor(uv.x)) * Float(w)))))
                let y = min(h - 1, max(0, Int(floor((uv.y - floor(uv.y)) * Float(h)))))
                let index = (x + y * w) * 4
                let bytes = levels[level]
                return SIMD4(
                    RasterColor.linear(bytes[index]), RasterColor.linear(bytes[index + 1]), RasterColor.linear(bytes[index + 2]), Float(bytes[index + 3]) / 255)
            }
            for triangle in [[0, 1, 2], [0, 2, 3]] {
                let a = projected[triangle[0]]
                let b = projected[triangle[1]]
                let c = projected[triangle[2]]
                let area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
                guard area.isFinite else { throw WorldError.invalid("Projection geometry exceeds its numeric range") }
                if abs(area) < 0.00001 || face.singleSided && area * winding >= 0 { continue }
                let direction: Float = area > 0 ? 1 : -1
                func ownsEdge(_ start: SIMD3<Float>, _ end: SIMD3<Float>) -> Bool {
                    let delta = (end - start) * direction
                    return delta.y < 0 || delta.y == 0 && delta.x > 0
                }
                let ownsU = ownsEdge(b, c)
                let ownsV = ownsEdge(c, a)
                let ownsW = ownsEdge(a, b)
                let x0 = Int(max(0, min(Float(width), floor(min(a.x, b.x, c.x)))))
                let x1 = Int(min(Float(width - 1), max(-1, ceil(max(a.x, b.x, c.x)))))
                let y0 = Int(max(0, min(Float(height), floor(min(a.y, b.y, c.y)))))
                let y1 = Int(min(Float(height - 1), max(-1, ceil(max(a.y, b.y, c.y)))))
                guard x0 <= x1, y0 <= y1 else { continue }
                let ua = face.uv[triangle[0]]
                let ub = face.uv[triangle[1]] - ua
                let uc = face.uv[triangle[2]] - ua
                let dx = (ub * (c.y - a.y) - uc * (b.y - a.y)) / area * SIMD2(Float(tw), Float(th))
                let dy = (uc * (b.x - a.x) - ub * (c.x - a.x)) / area * SIMD2(Float(tw), Float(th))
                let footprint = max(length(dx), length(dy))
                guard footprint.isFinite else { throw WorldError.invalid("Projection texture coordinates exceed their numeric range") }
                let lod = min(Float(levels.count - 1), log2(max(1, footprint)))
                let level = Int(lod)
                let fraction = lod - Float(level)
                for y in y0...y1 {
                    for x in x0...x1 {
                        let px = Float(x) + 0.5
                        let py = Float(y) + 0.5
                        let edges =
                            SIMD3(
                                (c.x - b.x) * (py - b.y) - (c.y - b.y) * (px - b.x),
                                (a.x - c.x) * (py - c.y) - (a.y - c.y) * (px - c.x),
                                (b.x - a.x) * (py - a.y) - (b.y - a.y) * (px - a.x)) * direction
                        guard edges.x > 0 || edges.x == 0 && ownsU,
                            edges.y > 0 || edges.y == 0 && ownsV,
                            edges.z > 0 || edges.z == 0 && ownsW
                        else { continue }
                        let weights = edges / abs(area)
                        let (u, v, w) = (weights.x, weights.y, weights.z)
                        let z = u * a.z + v * b.z + w * c.z
                        let index = x + y * width
                        guard strictDepth ? z < depth[index] - 0.00001 : z <= depth[index] + 0.00001 else { continue }
                        let uv = face.uv[triangle[0]] * u + face.uv[triangle[1]] * v + face.uv[triangle[2]] * w
                        guard uv.x.isFinite, uv.y.isFinite else { throw WorldError.invalid("Projection texture coordinates exceed their numeric range") }
                        var texel = sample(uv, level: level)
                        if fraction > 0 {
                            texel = texel * (1 - fraction) + sample(uv, level: level + 1) * fraction
                        }
                        let tint = face.color(at: triangle[0]) * u + face.color(at: triangle[1]) * v + face.color(at: triangle[2]) * w
                        let alpha = texel.w * face.color.w
                        guard alpha >= face.material.cutoff else { continue }
                        let opacity = RenderSurfaceOpacity(alpha, face.material.flags)
                        let oldAlpha = Float(pixels[index * 4 + 3]) / 255
                        let newAlpha = opacity + oldAlpha * (1 - opacity)
                        for channel in 0..<3 {
                            let color = texel[channel] * max(0, tint[channel])
                            let blended = (color * opacity + RasterColor.linear(pixels[index * 4 + channel]) * oldAlpha * (1 - opacity)) / max(newAlpha, 0.0001)
                            pixels[index * 4 + channel] = RasterColor.encoded(blended)
                        }
                        pixels[index * 4 + 3] = UInt8(clamping: Int(newAlpha * 255))
                        if face.material.alpha != .blend { depth[index] = z }
                    }
                }
            }
        }
        return RasterImage(width: width, height: height, pixels: pixels)
    }
}
