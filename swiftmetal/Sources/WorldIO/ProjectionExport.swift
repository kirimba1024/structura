import Foundation

extension OrthographicRaster {
    static func fourViews(_ mesh: SurfaceMesh,materials: MaterialLibrary,maxSide: Int = 512) throws -> RasterImage {
        try sheet(mesh,materials: materials,views: ["hero","hero-right","hero-back","hero-bottom"],columns: 2,maxSide: maxSide)
    }

    static func sheet(_ mesh: SurfaceMesh,materials: MaterialLibrary,views: [String],columns: Int,maxSide: Int = 512) throws -> RasterImage {
        let images = try views.map { try render(mesh,materials: materials,view: $0,maxSide: maxSide) }
        let side = max(images.map(\.width).max() ?? 1,images.map(\.height).max() ?? 1),width = side*columns,height = side*((views.count+columns-1)/columns)
        var pixels = [UInt8](repeating: 0,count: width*height*4)
        for (i,image) in images.enumerated() {
            let dx = i%columns*side+(side-image.width)/2,dy = i/columns*side+(side-image.height)/2
            for y in 0..<image.height {
                let target = ((dy+y)*width+dx)*4,source = y*image.width*4
                pixels.replaceSubrange(target..<(target+image.width*4),with: image.pixels[source..<(source+image.width*4)])
            }
        }
        return RasterImage(width: width,height: height,pixels: pixels)
    }
}

enum VectorPlanExport {
    static func svg(_ value: BlockClipboard,materials: MaterialLibrary,projection: MapProjection) throws -> Data {
        let bounds = value.selection(at: BlockPosition(x: 0,y: 0,z: 0))
        let geometry = MapGeometry(bounds: bounds,projection: projection,mode: .surface,plane: 0)
        let map = try MapProjectionRaster.build(geometry,columns: value.columns(),materials: materials)
        var body = "",count = 0
        for y in 0..<geometry.height {
            var x = 0
            while x < geometry.width {
                let start = x,index = (x+y*geometry.width)*4,color = Array(map.pixels[index..<(index+3)])
                x += 1
                while x < geometry.width {
                    let next = (x+y*geometry.width)*4
                    if (map.depths[x+y*geometry.width] < 0) != (map.depths[start+y*geometry.width] < 0) || !map.pixels[next..<(next+3)].elementsEqual(color) { break }
                    x += 1
                }
                if map.depths[start+y*geometry.width] < 0 { continue }
                count += 1
                guard count <= 100_000 else { throw WorldError.invalid("Vector plan exceeds 100,000 elements") }
                let hex = color.map { String(format: "%02x",$0) }.joined()
                body += "<rect x=\"\(start)\" y=\"\(y)\" width=\"\(x-start)\" height=\"1\" fill=\"#\(hex)\"/>"
            }
        }
        return Data("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(geometry.width) \(geometry.height)\" shape-rendering=\"crispEdges\">\(body)</svg>".utf8)
    }
}
