import Foundation

struct SignText {
    let library: ObjectModels

    func quads(state: BlockState,data: NBT,approximate: inout Set<String>) -> [ObjectQuad] {
        let name = state.name, hanging = name.contains("hanging_sign"), wall = name.contains("_wall_")
        let scale: Float = hanging ? 0.9/64 : 1/96, lineHeight: Float = hanging ? 9 : 10
        let maximumWidth: Float = hanging ? 60 : 90
        let centerY: Float = hanging ? 5/16 : 0.5+8*(2/3)/16-(wall ? 5/16 : 0)
        let near: Float = hanging ? 7/16 : 0.5-(2/3)/16+(wall ? 7/16 : 0)
        let far: Float = hanging ? 9/16 : 0.5+(2/3)/16
        let texture = "font/ascii"
        guard library.atlas.tiles[texture] != nil else { return [] }
        var result: [ObjectQuad] = []
        for (side,front) in [("front_text",true),("back_text",false)] {
            var lines = data[side]?["messages"]?.items.compactMap(\.text) ?? []
            if front && lines.isEmpty { lines = (1...4).map { data["Text\($0)"]?.text ?? "" } }
            let color = data[side]?["color"]?.text ?? "black", tint = BlockObjectDetails.dyes[BlockObjectDetails.colorNames.firstIndex(of: color) ?? 15]
            let direction: Float = front && !wall ? 1 : -1
            let z = (direction > 0 ? far : near)+direction*0.08/16
            for (row,raw) in lines.prefix(4).enumerated() {
                let text: String
                if let value = raw.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: value,options: .fragmentsAllowed) { text = plain(object) }
                else { text = raw }
                let codes = text.unicodeScalars.prefix(128).map { scalar -> Int in
                    if scalar.value < 32 || scalar.value > 126 { approximate.insert("Sign glyph: \(scalar)"); return 63 }
                    return Int(scalar.value)
                }
                let advances = codes.map { advance($0) }
                let width = Float(max(0,advances.reduce(0,+)-1)), step = scale*min(1,maximumWidth/max(1,width))
                var cursor = 0.5-direction*width*step/2
                let top = centerY+(2-Float(row))*lineHeight*scale
                for (code,advance) in zip(codes,advances) {
                    let edge = cursor+direction*Float(advance-1)*step
                    let points: [SIMD3<Float>] = [SIMD3(cursor,top,z),SIMD3(edge,top,z),SIMD3(edge,top-8*step,z),SIMD3(cursor,top-8*step,z)]
                    let u = Float(code%16*8), v = Float(code/16*8), w = Float(advance-1)
                    result.append(ObjectQuad(points: points,uv: [SIMD2(u,v),SIMD2(u+w,v),SIMD2(u+w,v+8),SIMD2(u,v+8)].map { library.atlas.uv($0,texture: texture) },tint: tint))
                    cursor += direction*Float(advance)*step
                }
            }
        }
        return result
    }

    private func advance(_ code: Int) -> Int {
        if code == 32 { return 4 }
        let atlas = library.atlas, tile = atlas.tiles["font/ascii"]!
        let x = Int(tile.origin.x)+code%16*8, y = Int(tile.origin.y)+code/16*8
        for column in (0..<8).reversed() {
            if (0..<8).contains(where: { atlas.pixels[((y+$0)*atlas.width+x+column)*4+3] > 0 }) { return column+2 }
        }
        return 4
    }

    private func plain(_ object: Any) -> String {
        if let text = object as? String { return text }
        if let list = object as? [Any] { return list.map(plain).joined() }
        if let fields = object as? [String:Any] { return (fields["text"] as? String ?? "")+(fields["extra"] as? [Any] ?? []).map(plain).joined() }
        return ""
    }
}
