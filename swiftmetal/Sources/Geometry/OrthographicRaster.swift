import Foundation
import simd

struct RasterImage: Sendable {
    let width: Int
    let height: Int
    let pixels: [UInt8]
}

enum OrthographicRaster {
    static let views = ["front","back","left","right","top","bottom","hero","hero-back","hero-left","hero-right"]

    static func render(_ mesh: SurfaceMesh,materials: MaterialLibrary,view: String,maxSide: Int = 1024) throws -> RasterImage {
        guard views.contains(view) || view == "hero-bottom",(16...4096).contains(maxSide) else { throw WorldError.invalid("Invalid projection settings") }
        func project(_ p: SIMD3<Float>) -> SIMD3<Float> {
            switch view {
            case "front": return SIMD3(p.x,-p.y,p.z)
            case "back": return SIMD3(-p.x,-p.y,-p.z)
            case "left": return SIMD3(p.z,-p.y,p.x)
            case "right": return SIMD3(-p.z,-p.y,-p.x)
            case "top": return SIMD3(p.x,p.z,-p.y)
            case "hero","hero-back","hero-left","hero-right","hero-bottom":
                let angle: Float = view == "hero" ? .pi/4 : view == "hero-back" ? .pi*5/4 : view == "hero-left" ? .pi*3/4 : .pi*7/4
                let x = p.x*cos(angle)-p.z*sin(angle),z = p.x*sin(angle)+p.z*cos(angle)
                let vertical: Float = view == "hero-bottom" ? -1 : 1
                return SIMD3(x,-p.y*0.8164966+z*0.5773503*vertical,-p.y*0.5773503*vertical-z*0.8164966)
            default: return SIMD3(p.x,-p.z,p.y)
            }
        }
        let points = mesh.faces.flatMap { $0.points.map(project) }
        guard let first = points.first else { return RasterImage(width: 1,height: 1,pixels: [0,0,0,0]) }
        let low = points.reduce(first) { simd_min($0,$1) },high = points.reduce(first) { simd_max($0,$1) }
        let scale = min(16,Float(maxSide-4)/max(1,max(high.x-low.x,high.y-low.y)))
        let width = max(1,Int(ceil((high.x-low.x)*scale))+4),height = max(1,Int(ceil((high.y-low.y)*scale))+4)
        return try raster(mesh,materials: materials,width: width,height: height) { point in
            let p = project(point)
            return SIMD3((p.x-low.x)*scale+2,(p.y-low.y)*scale+2,p.z)
        }
    }

    static func tile(_ mesh: SurfaceMesh,materials: MaterialLibrary,projection: MapProjection,side: Int) throws -> RasterImage {
        guard (1...64).contains(side) else { throw WorldError.invalid("Invalid map tile size") }
        return try raster(mesh,materials: materials,width: side,height: side) { p in
            let x = p[projection.horizontalAxis],y = p[projection.verticalAxis],z = p[projection.depthAxis]
            return SIMD3((projection.reverseHorizontal ? 1-x : x)*Float(side),
                (projection.reverseVertical ? 1-y : y)*Float(side),projection.reverseDepth ? -z : z)
        }
    }

    private static func raster(_ mesh: SurfaceMesh,materials: MaterialLibrary,width: Int,height: Int,project: (SIMD3<Float>) -> SIMD3<Float>) throws -> RasterImage {
        var pixels = [UInt8](repeating: 0,count: width*height*4),depth = [Float](repeating: .infinity,count: width*height)
        let ordered = mesh.faces.sorted {
            if ($0.color.w < 1) != ($1.color.w < 1) { return $0.color.w >= 1 }
            return project($0.points.reduce(.zero,+)/4).z > project($1.points.reduce(.zero,+)/4).z
        }
        for (number,face) in ordered.enumerated() {
            if number%256 == 0 { try Task.checkCancellation() }
            let projected = face.points.map(project)
            let texture: [UInt8],tw: Int,th: Int
            if face.texture == -1,let atlas = materials.objects?.atlas { texture = atlas.pixels; tw = atlas.width; th = atlas.height }
            else {
                guard materials.textures.indices.contains(face.texture) else { throw WorldError.invalid("Projection texture is missing") }
                texture = materials.textures[face.texture].rgba; tw = 16; th = 16
            }
            for triangle in [[0,1,2],[0,2,3]] {
                let a = projected[triangle[0]],b = projected[triangle[1]],c = projected[triangle[2]]
                let area = (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x)
                if abs(area) < 0.00001 { continue }
                let x0 = max(0,Int(floor(min(a.x,b.x,c.x)))),x1 = min(width-1,Int(ceil(max(a.x,b.x,c.x))))
                let y0 = max(0,Int(floor(min(a.y,b.y,c.y)))),y1 = min(height-1,Int(ceil(max(a.y,b.y,c.y))))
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
                    let tx = min(tw-1,max(0,Int(floor((uv.x-floor(uv.x))*Float(tw))))),ty = min(th-1,max(0,Int(floor((uv.y-floor(uv.y))*Float(th)))))
                    let sample = (tx+ty*tw)*4
                    let tint = face.color(at: triangle[0])*u+face.color(at: triangle[1])*v+face.color(at: triangle[2])*w
                    let alpha = Float(texture[sample+3])/255*face.color.w
                    guard face.color.w < 1 ? alpha > 0 : alpha >= 0.5 else { continue }
                    let opacity = face.color.w < 1 ? alpha : 1
                    let oldAlpha = Float(pixels[index*4+3])/255,newAlpha = opacity+oldAlpha*(1-opacity)
                    for channel in 0..<3 {
                        let color = Float(texture[sample+channel])*pow(max(0,tint[channel]),1/2.2)
                        let blended = (color*opacity+Float(pixels[index*4+channel])*oldAlpha*(1-opacity))/max(newAlpha,0.0001)
                        pixels[index*4+channel] = UInt8(clamping: Int(blended.rounded()))
                    }
                    pixels[index*4+3] = UInt8(clamping: Int(newAlpha*255))
                    if face.color.w >= 1 { depth[index] = z }
                } }
            }
        }
        return RasterImage(width: width,height: height,pixels: pixels)
    }
}
