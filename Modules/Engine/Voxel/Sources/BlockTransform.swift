import WorldModel
import Foundation

package struct BlockTransform: Sendable {
    package let axis: BlockAxis
    package let mirror: Bool

    package func vector(_ p: SIMD3<Int>) -> SIMD3<Int> {
        if mirror { var result = p; result[axis.index] = -result[axis.index]; return result }
        switch axis {
        case .x: return SIMD3(p.x,-p.z,p.y)
        case .y: return SIMD3(-p.z,p.y,p.x)
        case .z: return SIMD3(-p.y,p.x,p.z)
        }
    }

    package func point(_ p: BlockPosition,size: SIMD3<Int>) -> BlockPosition {
        let end = vector(size &- SIMD3(repeating: 1))
        let v = vector(SIMD3(p.x,p.y,p.z)) &- SIMD3(min(0,end.x),min(0,end.y),min(0,end.z))
        return BlockPosition(x: v.x,y: v.y,z: v.z)
    }

    package func direction(_ name: String) -> String {
        BlockDirection(rawValue: name).map { direction($0).rawValue } ?? name
    }

    package func direction(_ value: BlockDirection) -> BlockDirection {
        let result = vector(value.vector)
        return BlockDirection.allCases.first { $0.vector == result }!
    }

    package func state(_ state: BlockState,allowed: [String: Set<String>] = [:]) throws -> BlockState {
        let horizontal = mirror ? axis != .y : axis == .y
        var result: [String: String] = [:]
        for (key,original) in state.properties {
            let property = SpatialProperty(rawValue: key)
            if !mirror,axis != .y,property == .facing,
               allowed[key]?.isSuperset(of: ["up","down","north","south","east","west"]) != true {
                throw WorldError.invalid("This block cannot be tilted: \(state.name)")
            }
            let directionKey = BlockDirection(rawValue: key)
            let target = directionKey.map { direction($0).rawValue } ?? key
            let value = try transformedValue(original,property: property,horizontal: horizontal,state: state)
            if property == .axis,let values = allowed[target],!values.contains(value) {
                throw WorldError.invalid("No supported orientation for \(state.name): \(target)=\(value)")
            }
            if !horizontal && (property != nil || directionKey != nil) && property != .axis {
                guard allowed[target]?.contains(value) == true else {
                    throw WorldError.invalid("No supported orientation for \(state.name): \(target)=\(value)")
                }
            }
            result[target] = value
        }
        return BlockState(name: state.name,properties: result)
    }

    private func transformedValue(_ value: String,property: SpatialProperty?,horizontal: Bool,state: BlockState) throws -> String {
        switch property {
        case .facing:
            guard let direction = BlockDirection(rawValue: value) else { throw WorldError.invalid("Unsupported block direction: \(value)") }
            return self.direction(direction).rawValue
        case .axis:
            guard let source = BlockAxis(rawValue: value.uppercased()) else { throw WorldError.invalid("Invalid block axis") }
            var basis = SIMD3<Int>.zero
            basis[source.index] = 1
            let turned = vector(basis)
            let target = BlockAxis.allCases.first { turned[$0.index] != 0 }!
            return target.rawValue.lowercased()
        case .orientation:
            return try value.split(separator: "_").map { component in
                guard let direction = BlockDirection(rawValue: String(component)) else { throw WorldError.invalid("Unsupported block orientation: \(value)") }
                return self.direction(direction).rawValue
            }.joined(separator: "_")
        case .rotation:
            guard horizontal,let rotation = BlockRotation(value) else { throw WorldError.invalid("This block rotation cannot be represented after the transform") }
            return String(rotation.transformed(by: self))
        case .shape:
            if mirror,axis == .y,StairShape(rawValue: value) != nil { return value }
            guard horizontal else { throw WorldError.invalid("This block shape cannot be tilted: \(state.name)") }
            if let stair = StairShape(rawValue: value) { return mirror ? stair.mirrored.rawValue : value }
            if let rail = RailShape(rawValue: value) { return rail.transformed(by: self).rawValue }
            return value
        case .hinge, .type:
            if horizontal && mirror,let handedness = Handedness(rawValue: value) { return handedness.opposite.rawValue }
            if !horizontal && mirror,let placement = VerticalPlacement(rawValue: value) { return placement.opposite.rawValue }
            return value
        case .half, .face, .attachment:
            guard horizontal || mirror else { throw WorldError.invalid("This block cannot be tilted: \(state.name)") }
            if !horizontal,let placement = VerticalPlacement(rawValue: value) { return placement.opposite.rawValue }
            return value
        case nil: return value
        }
    }
    package init(axis: BlockAxis, mirror: Bool) {
        self.axis = axis
        self.mirror = mirror
    }

}

extension BlockClipboard {
    package func supportedRotationAxes(allowed: [String: [String: Set<String>]],check: @Sendable () throws -> Void = {}) throws -> Set<BlockAxis> {
        try check()
        try validate()
        var supported: Set<BlockAxis> = []
        for axis in BlockAxis.allCases {
            let transform = BlockTransform(axis: axis,mirror: false)
            var states = palette,objects = objects,entities = entities ?? [],size = size
            do {
                for _ in 0..<4 {
                    states = try states.map { state in
                        try check()
                        return try transform.state(state,allowed: allowed[state.name] ?? [:])
                    }
                    objects = try objects.map { object in try check(); return try transform.blockEntity(object,size: size,dataVersion: dataVersion) }
                    entities = try entities.map { entity in try check(); return try transform.entity(entity,size: size,dataVersion: dataVersion,scope: anchorScope) }
                    let dimensions = transform.vector(size)
                    size = SIMD3(abs(dimensions.x),abs(dimensions.y),abs(dimensions.z))
                }
                supported.insert(axis)
            } catch is CancellationError { throw CancellationError() }
            catch {}
        }
        return supported
    }

    package func transformed(_ transform: BlockTransform,allowed: [String: [String: Set<String>]] = [:]) throws -> Self {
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
        let transformed = try objects.map { try transform.blockEntity($0,size: size,dataVersion: dataVersion) }
        let nodes = try entities?.map { try transform.entity($0,size: size,dataVersion: dataVersion,scope: anchorScope) }
        let result = Self(dataVersion: dataVersion,size: dimensions,palette: mapped,indices: output,objects: transformed,entities: nodes,entityScope: anchorScope)
        try result.validate(); return result
    }
}
