import Foundation

enum MapTextureRaster {
    static func build(_ map: ProjectedMap,geometry: MapGeometry,columns: [ColumnAddress: ChunkColumn],materials: MaterialLibrary,scale: Int) throws -> Data {
        let width = geometry.width*scale,height = geometry.height*scale
        var pixels = [UInt8](repeating: 0,count: width*height*4),tiles: [String: RasterImage] = [:]
        for y in 0..<geometry.height {
            try Task.checkCancellation()
            for x in 0..<geometry.width {
                let index = x+y*geometry.width,start = Int(map.depths[index])
                var color = [Float](repeating: 0,count: scale*scale*4)
                if start >= 0 {
                    let end = geometry.mode == .slice ? start+1 : geometry.depth
                    for depth in start..<end {
                        let point = geometry.position(x: x,y: y,depth: depth)
                        guard let column = columns[point.column] else { break }
                        let state = column.sections[point.section]?.state(point.x & 15,point.y & 15,point.z & 15) ?? BlockFill.air
                        if state.isOmitted { break }
                        if state.isAir { continue }
                        let object = column.blockEntities.first { $0.position == point }?.moved(to: BlockPosition(x: 0,y: 0,z: 0))
                        let biome = column.biomes?[point.section]?.name(point.x,point.y,point.z) ?? "minecraft:plains"
                        let key = state.identifier+biome+(try object.map { try SNBT.encode($0.data) } ?? "")
                        let tile: RasterImage
                        if let cached = tiles[key] { tile = cached }
                        else {
                            let value = BlockClipboard(dataVersion: column.dataVersion,size: SIMD3(repeating: 1),palette: [state],indices: [0],objects: object.map { [$0] } ?? [])
                            tile = try OrthographicRaster.tile(SurfaceMesh.build(value,materials: materials,biome: biome),materials: materials,projection: geometry.projection,side: scale)
                            if tiles.count >= 2048 { tiles.removeAll(keepingCapacity: true) }
                            tiles[key] = tile
                        }
                        var covered = true
                        for i in stride(from: 0,to: color.count,by: 4) {
                            let remaining = 1-color[i+3],alpha = Float(tile.pixels[i+3])/255
                            for channel in 0..<3 { color[i+channel] += Float(tile.pixels[i+channel])*alpha*remaining }
                            color[i+3] += alpha*remaining
                            if color[i+3] < 0.995 { covered = false }
                        }
                        if covered { break }
                    }
                }
                let background: Float = (x/8+y/8)%2 == 0 ? 205 : 214
                for py in 0..<scale { for px in 0..<scale {
                    let target = ((x*scale+px)+(y*scale+py)*width)*4,source = (px+py*scale)*4
                    for channel in 0..<3 { pixels[target+channel] = UInt8(clamping: Int((color[source+channel]+background*(1-color[source+3])).rounded())) }
                    pixels[target+3] = 255
                } }
            }
        }
        return Data(pixels)
    }
}
