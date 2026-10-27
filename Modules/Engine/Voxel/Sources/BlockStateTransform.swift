import WorldModel
import Foundation

extension BlockTransform {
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
        case .facing, .verticalDirection:
            guard let direction = BlockDirection(rawValue: value) else { throw WorldError.invalid("Unsupported block direction: \(value)") }
            let turned = self.direction(direction)
            if property == .verticalDirection,turned != .up,turned != .down {
                throw WorldError.invalid("This vertical block direction cannot be tilted: \(state.name)")
            }
            return turned.rawValue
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
            if horizontal { return value }
            if let placement = VerticalPlacement(rawValue: value) { return try vertical(placement,state: state).rawValue }
            return value
        case .half, .face, .attachment:
            guard horizontal || mirror else { throw WorldError.invalid("This block cannot be tilted: \(state.name)") }
            if horizontal { return value }
            if let placement = VerticalPlacement(rawValue: value) { return try vertical(placement,state: state).rawValue }
            return value
        case .hanging:
            guard value == "true" || value == "false" else { throw WorldError.invalid("Invalid hanging orientation: \(state.name)") }
            if horizontal { return value }
            let placement: VerticalPlacement = value == "true" ? .ceiling : .floor
            return try vertical(placement,state: state) == .ceiling ? "true" : "false"
        case nil: return value
        }
    }

    private func vertical(_ placement: VerticalPlacement,state: BlockState) throws -> VerticalPlacement {
        let up = vector(SIMD3(0,1,0))
        guard abs(up.y) == 1 else { throw WorldError.invalid("This vertical placement cannot be tilted: \(state.name)") }
        return up.y < 0 ? placement.opposite : placement
    }
}
