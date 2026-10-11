import FileIO
import Voxel
import Meshing
import Assets
import WorldModel
import Foundation

package enum VOXExport {
    package static func encode(_ value: BlockClipboard,materials: MaterialLibrary) throws -> Data {
        try value.validate()
        var palette: [SIMD4<UInt8>] = [],lookup: [SIMD4<UInt8>: UInt8] = [:]
        var groups: [SIMD3<Int>: [UInt8]] = [:]
        for (i,index) in value.indices.enumerated() where index != BlockClipboard.omitted {
            let state = value.palette[Int(index)]
            if state.isAir { continue }
            let color = materials.averageColor(for: state)
            let quantized = SIMD4<UInt8>(color.x & 0xe0,color.y & 0xe0,color.z & 0xc0,255)
            let id: UInt8
            if let existing = lookup[quantized] { id = existing }
            else if palette.count < 255 { palette.append(quantized); id = UInt8(palette.count); lookup[quantized] = id }
            else {
                let best = palette.indices.min { a,b in
                    func distance(_ c: SIMD4<UInt8>) -> Int { (0..<3).reduce(0) { $0+Int(c[$1]).distance(to: Int(quantized[$1]))*Int(c[$1]).distance(to: Int(quantized[$1])) } }
                    return distance(palette[a]) < distance(palette[b])
                }!
                id = UInt8(best+1); lookup[quantized] = id
            }
            let p = SIMD3(i%value.size.x,value.size.z-1-i/value.size.x%value.size.z,i/(value.size.x*value.size.z))
            let group = SIMD3(p.x/256,p.y/256,p.z/256)
            groups[group,default: []].append(contentsOf: [UInt8(p.x%256),UInt8(p.y%256),UInt8(p.z%256),id])
        }
        var children = Data()
        let keys = groups.keys.sorted { $0.z != $1.z ? $0.z < $1.z : $0.y != $1.y ? $0.y < $1.y : $0.x < $1.x }
        children += chunk("PACK",ints([keys.count]))
        for key in keys {
            children += chunk("SIZE",ints([256,256,256]))
            children += chunk("XYZI",ints([groups[key]!.count/4])+Data(groups[key]!))
        }
        children += chunk("nTRN",ints([0])+dictionary([:])+ints([1,-1,-1,1])+dictionary([:]))
        children += chunk("nGRP",ints([1])+dictionary([:])+ints([keys.count]+keys.indices.map { 2+$0*2 }))
        for (i,key) in keys.enumerated() {
            let translation = "\(key.x*256+128) \(key.y*256+128) \(key.z*256+128)"
            children += chunk("nTRN",ints([2+i*2])+dictionary([:])+ints([3+i*2,-1,-1,1])+dictionary(["_t":translation]))
            children += chunk("nSHP",ints([3+i*2])+dictionary([:])+ints([1,i])+dictionary([:]))
        }
        var rgba = Data()
        for i in 0..<256 { let color = i < palette.count ? palette[i] : SIMD4<UInt8>.zero; rgba.append(contentsOf: [color.x,color.y,color.z,color.w]) }
        children += chunk("RGBA",rgba)
        return Data("VOX ".utf8)+ints([150])+chunk("MAIN",Data(),children: children)
    }

    private static func ints(_ values: [Int]) -> Data {
        var data = Data()
        for value in values { data.appendLittleEndian(Int32(value)) }
        return data
    }
    private static func dictionary(_ fields: [String: String]) -> Data {
        var result = ints([fields.count])
        for key in fields.keys.sorted() { for text in [key,fields[key]!] { let bytes = Data(text.utf8); result += ints([bytes.count])+bytes } }
        return result
    }
    private static func chunk(_ name: String,_ data: Data,children: Data = Data()) -> Data { Data(name.utf8)+ints([data.count,children.count])+data+children }
}
