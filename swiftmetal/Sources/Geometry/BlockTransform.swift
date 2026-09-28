import Foundation

enum BlockAxis: String, CaseIterable, Sendable {
    case x = "X", y = "Y", z = "Z"
    var index: Int { self == .x ? 0 : self == .y ? 1 : 2 }
}

struct BlockTransform: Sendable {
    let axis: BlockAxis
    let mirror: Bool

    func vector(_ p: SIMD3<Int>) -> SIMD3<Int> {
        if mirror { var result = p; result[axis.index] = -result[axis.index]; return result }
        switch axis {
        case .x: return SIMD3(p.x,-p.z,p.y)
        case .y: return SIMD3(-p.z,p.y,p.x)
        case .z: return SIMD3(-p.y,p.x,p.z)
        }
    }

    func point(_ p: BlockPosition,size: SIMD3<Int>) -> BlockPosition {
        let end = vector(size &- SIMD3(repeating: 1))
        let v = vector(SIMD3(p.x,p.y,p.z)) &- SIMD3(min(0,end.x),min(0,end.y),min(0,end.z))
        return BlockPosition(x: v.x,y: v.y,z: v.z)
    }

    func direction(_ name: String) -> String {
        let directions: [String: SIMD3<Int>] = ["east":SIMD3(1,0,0),"west":SIMD3(-1,0,0),"up":SIMD3(0,1,0),"down":SIMD3(0,-1,0),"south":SIMD3(0,0,1),"north":SIMD3(0,0,-1)]
        guard let value = directions[name] else { return name }
        let transformed = vector(value)
        return directions.first { $0.value == transformed }!.key
    }

    func state(_ state: BlockState,allowed: [String: Set<String>] = [:]) throws -> BlockState {
        let horizontal = mirror ? axis != .y : axis == .y
        let spatial: Set<String> = ["facing","axis","rotation","orientation","shape","hinge","type","half","face","attachment","north","south","east","west","up","down"]
        let directional: Set<String> = ["north","south","east","west","up","down"]
        var result: [String: String] = [:]
        for (key,original) in state.properties {
            var value = original
            let target = directional.contains(key) ? direction(key) : key
            switch key {
            case "facing": value = direction(value)
            case "axis":
                guard let i = ["x","y","z"].firstIndex(of: value) else { throw WorldError.invalid("Invalid block axis") }
                var v = SIMD3<Int>.zero; v[i] = 1
                let turned = vector(v)
                value = ["x","y","z"][(0..<3).first { turned[$0] != 0 }!]
            case "orientation": value = value.split(separator: "_").map { direction(String($0)) }.joined(separator: "_")
            case "rotation":
                guard horizontal,let n = Int(value),(0..<16).contains(n) else { throw WorldError.invalid("This block rotation cannot be represented after the transform") }
                value = String(((mirror ? axis == .x ? -n : 8-n : n+4)%16+16)%16)
            case "shape":
                guard horizontal else { throw WorldError.invalid("This block shape cannot be tilted: \(state.name)") }
                if ["inner_left","inner_right","outer_left","outer_right"].contains(value) {
                    if mirror { value = value.replacingOccurrences(of: "left",with: "LEFT").replacingOccurrences(of: "right",with: "left").replacingOccurrences(of: "LEFT",with: "right") }
                } else {
                    var parts = value.split(separator: "_").map { direction(String($0)) }
                    let order = ["north","south","east","west"]
                    if parts.count == 2,parts.allSatisfy({ order.contains($0) }) { parts.sort { order.firstIndex(of: $0)! < order.firstIndex(of: $1)! } }
                    value = parts.joined(separator: "_")
                }
            case "hinge","type":
                if horizontal && mirror { value = ["left":"right","right":"left"][value] ?? value }
                if !horizontal && mirror { value = ["top":"bottom","bottom":"top"][value] ?? value }
            case "half","face","attachment":
                guard horizontal || mirror else { throw WorldError.invalid("This block cannot be tilted: \(state.name)") }
                if !horizontal { value = ["top":"bottom","bottom":"top","upper":"lower","lower":"upper","floor":"ceiling","ceiling":"floor"][value] ?? value }
            default: break
            }
            if !horizontal && spatial.contains(key) && key != "axis" {
                guard allowed[target]?.contains(value) == true else { throw WorldError.invalid("No supported orientation for \(state.name): \(target)=\(value)") }
            }
            result[target] = value
        }
        return BlockState(name: state.name,properties: result)
    }
}

extension BlockClipboard {
    func transformed(_ transform: BlockTransform,allowed: [String: [String: Set<String>]] = [:]) throws -> Self {
        try validate()
        let v = transform.vector(size), dimensions = SIMD3(abs(v.x),abs(v.y),abs(v.z))
        var mapped: [BlockState] = [], paletteMap: [UInt32] = []
        var lookup: [BlockState: UInt32] = [:]
        for state in palette {
            let next = try transform.state(state,allowed: allowed[state.name] ?? [:])
            if lookup[next] == nil { lookup[next] = UInt32(mapped.count); mapped.append(next) }
            paletteMap.append(lookup[next]!)
        }
        var output = [UInt32](repeating: Self.omitted,count: indices.count)
        for (i,index) in indices.enumerated() where index != Self.omitted {
            let p = BlockPosition(x: i%size.x,y: i/(size.x*size.z),z: i/size.x%size.z)
            let target = transform.point(p,size: size)
            output[target.x+target.z*dimensions.x+target.y*dimensions.x*dimensions.z] = paletteMap[Int(index)]
        }
        let transformed = try objects.map { object -> BlockEntity in
            if object.data["Rot"] != nil || object.data["facing"] != nil || object.data["Facing"] != nil {
                throw WorldError.invalid("This block entity contains orientation data that cannot yet be transformed: \(object.data["id"]?.text ?? "unknown")")
            }
            return object.moved(to: transform.point(object.position,size: size))
        }
        let result = Self(dataVersion: dataVersion,size: dimensions,palette: mapped,indices: output,objects: transformed)
        try result.validate(); return result
    }
}
