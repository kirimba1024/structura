import Voxel
import Assets
import WorldModel
import Foundation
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

package enum OrthographicRaster {
    package static func selection(_ mesh: SurfaceMesh,materials: MaterialLibrary,geometry: MapGeometry,origin: BlockPosition,pixelsPerBlock: Int) throws -> RasterImage {
        guard pixelsPerBlock > 0,geometry.width > 0,geometry.height > 0,
              geometry.width <= 4096/pixelsPerBlock,geometry.height <= 4096/pixelsPerBlock else { throw WorldError.invalid("Selection image is too large") }
        let width = geometry.width*pixelsPerBlock,height = geometry.height*pixelsPerBlock
        let offset = SIMD3<Float>(origin.vector-geometry.bounds.lower.vector)
        return try raster(mesh,materials: materials,width: width,height: height) { point in
            let p = point+offset,projection = geometry.projection
            let x = p[projection.horizontalAxis],y = p[projection.verticalAxis],z = p[projection.depthAxis]
            return SIMD3((projection.reverseHorizontal ? Float(geometry.width)-x : x)*Float(pixelsPerBlock),
                (projection.reverseVertical ? Float(geometry.height)-y : y)*Float(pixelsPerBlock),projection.reverseDepth ? -z : z)
        }
    }

    package static func tile(_ mesh: SurfaceMesh,materials: MaterialLibrary,projection: MapProjection,side: Int) throws -> RasterImage {
        guard (1...64).contains(side) else { throw WorldError.invalid("Invalid map tile size") }
        return try raster(mesh,materials: materials,width: side,height: side) { p in
            let x = p[projection.horizontalAxis],y = p[projection.verticalAxis],z = p[projection.depthAxis]
            return SIMD3((projection.reverseHorizontal ? 1-x : x)*Float(side),
                (projection.reverseVertical ? 1-y : y)*Float(side),projection.reverseDepth ? -z : z)
        }
    }

    package static func thumbnail(_ mesh: SurfaceMesh,materials: MaterialLibrary,side: Int = 128,yaw: Float? = nil,fit: Bool = false) throws -> RasterImage {
        guard (16...256).contains(side) else { throw WorldError.invalid("Invalid thumbnail size") }
        let forward = yaw.map { simd_normalize(SIMD3<Float>(-sin($0),-0.55,-cos($0))) } ?? simd_normalize(SIMD3<Float>(-0.6,-0.55,-0.8))
        let right = simd_normalize(simd_cross(forward,SIMD3<Float>(0,1,0)))
        let up = simd_cross(right,forward)
        func rotate(_ p: SIMD3<Float>) -> SIMD3<Float> { SIMD3(simd_dot(p,right),-simd_dot(p,up),simd_dot(p,forward)) }
        let points = mesh.faces.flatMap { $0.points.map(rotate) }
        var lower = points.first ?? .zero,upper = lower
        for point in points { lower = min(lower,point); upper = max(upper,point) }
        let center = yaw != nil && !fit ? mesh.bounds.map { rotate(($0.lower+$0.upper)/2) } ?? .zero : (lower+upper)/2
        let diameter = yaw != nil && !fit ? mesh.bounds.map { simd_length($0.upper-$0.lower) } ?? 1 : max(upper.x-lower.x,upper.y-lower.y)
        let scale = Float(side-12)/max(0.01,diameter)
        return try raster(mesh,materials: materials,width: side,height: side,cullBackfaces: true) { p in
            let point = rotate(p)-center
            return SIMD3(point.x*scale+Float(side)/2,point.y*scale+Float(side)/2,point.z)
        }
    }

    package static func itemGUI(_ mesh: SurfaceMesh,materials: MaterialLibrary,transform: ItemGUITransform,side: Int = 32) throws -> RasterImage {
        guard (16...128).contains(side) else { throw WorldError.invalid("Invalid item icon size") }
        return try raster(mesh,materials: materials,width: side,height: side,cullBackfaces: true,blendTextures: true) { point in
            let p = transform.apply(point)
            return SIMD3((p.x+0.5)*Float(side),(0.5-p.y)*Float(side),-p.z)
        }
    }

    private static func raster(_ mesh: SurfaceMesh,materials: MaterialLibrary,width: Int,height: Int,cullBackfaces: Bool = false,blendTextures: Bool = false,project: (SIMD3<Float>) -> SIMD3<Float>) throws -> RasterImage {
        var pixels = [UInt8](repeating: 0,count: width*height*4),depth = [Float](repeating: .infinity,count: width*height)
        let origin = project(.zero)
        let x = project(SIMD3(1,0,0))-origin,y = project(SIMD3(0,1,0))-origin,z = project(SIMD3(0,0,1))-origin
        let winding: Float = simd_dot(simd_cross(x,y),z) < 0 ? -1 : 1
        let ordered = mesh.faces.sorted {
            if ($0.color.w < 1) != ($1.color.w < 1) { return $0.color.w >= 1 }
            if $0.overlay != $1.overlay { return !$0.overlay }
            return project($0.points.reduce(.zero,+)/4).z > project($1.points.reduce(.zero,+)/4).z
        }
        for (number,face) in ordered.enumerated() {
            if number%256 == 0 { try Task.checkCancellation() }
            let projected = face.points.map(project)
            guard projected.allSatisfy({ point in (0..<3).allSatisfy { point[$0].isFinite } }),
                  face.uv.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
                  (0...1).contains(face.color.w),
                  (0..<4).allSatisfy({ corner in (0..<4).allSatisfy { face.color(at: corner)[$0].isFinite } }) else {
                throw WorldError.invalid("Invalid projection geometry or color")
            }
            let texture: [UInt8],tw: Int,th: Int
            if face.texture == -1,let atlas = materials.objects?.atlas { texture = atlas.pixels; tw = atlas.width; th = atlas.height }
            else {
                guard materials.textures.indices.contains(face.texture) else { throw WorldError.invalid("Projection texture is missing") }
                texture = materials.textures[face.texture].rgba; tw = 16; th = 16
            }
            guard tw > 0,th > 0,tw <= Int.max/4/th,texture.count == tw*th*4 else { throw WorldError.invalid("Invalid projection texture dimensions") }
            for triangle in [[0,1,2],[0,2,3]] {
                let a = projected[triangle[0]],b = projected[triangle[1]],c = projected[triangle[2]]
                let area = (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x)
                guard area.isFinite else { throw WorldError.invalid("Projection geometry exceeds its numeric range") }
                if abs(area) < 0.00001 || (face.singleSided || cullBackfaces && face.texture >= 0 && face.color.w >= 1) && area*winding >= 0 { continue }
                let x0 = Int(max(0,min(Float(width),floor(min(a.x,b.x,c.x))))),x1 = Int(min(Float(width-1),max(-1,ceil(max(a.x,b.x,c.x)))))
                let y0 = Int(max(0,min(Float(height),floor(min(a.y,b.y,c.y))))),y1 = Int(min(Float(height-1),max(-1,ceil(max(a.y,b.y,c.y)))))
                guard x0 <= x1,y0 <= y1 else { continue }
                for y in y0...y1 { for x in x0...x1 {
                    let px = Float(x)+0.5,py = Float(y)+0.5
                    let v = ((px-a.x)*(c.y-a.y)-(py-a.y)*(c.x-a.x))/area
                    let w = ((b.x-a.x)*(py-a.y)-(b.y-a.y)*(px-a.x))/area,u = 1-v-w
                    guard u >= 0,v >= 0,w >= 0 else { continue }
                    if triangle[1] == 2 && w == 0 { continue }
                    let z = u*a.z+v*b.z+w*c.z,index = x+y*width
                    guard z <= depth[index]+0.00001 else { continue }
                    let uv = face.uv[triangle[0]]*u+face.uv[triangle[1]]*v+face.uv[triangle[2]]*w
                    guard uv.x.isFinite,uv.y.isFinite else { throw WorldError.invalid("Projection texture coordinates exceed their numeric range") }
                    let tx = min(tw-1,max(0,Int(floor((uv.x-floor(uv.x))*Float(tw))))),ty = min(th-1,max(0,Int(floor((uv.y-floor(uv.y))*Float(th)))))
                    let sample = (tx+ty*tw)*4
                    let tint = face.color(at: triangle[0])*u+face.color(at: triangle[1])*v+face.color(at: triangle[2])*w
                    let alpha = Float(texture[sample+3])/255*face.color.w
                    guard blendTextures || face.color.w < 1 ? alpha > 0 : alpha >= face.alphaCutoff else { continue }
                    let opacity = blendTextures || face.color.w < 1 ? alpha : 1
                    let oldAlpha = Float(pixels[index*4+3])/255,newAlpha = opacity+oldAlpha*(1-opacity)
                    for channel in 0..<3 {
                        let color = Float(texture[sample+channel])*pow(max(0,tint[channel]),1/2.2)
                        let blended = (color*opacity+Float(pixels[index*4+channel])*oldAlpha*(1-opacity))/max(newAlpha,0.0001)
                        pixels[index*4+channel] = UInt8(min(255,max(0,blended.rounded())))
                    }
                    pixels[index*4+3] = UInt8(clamping: Int(newAlpha*255))
                    if face.color.w >= 1 && (!blendTextures || alpha >= 1) { depth[index] = z }
                } }
            }
        }
        return RasterImage(width: width,height: height,pixels: pixels)
    }
}
