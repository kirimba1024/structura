import Foundation
import WorldModel

extension BlockTransform {
    private enum UnsupportedOrientation: Error { case state }

    package func state(_ state: BlockState, allowed: [String: Set<String>] = [:]) throws -> BlockState {
        do { return try exactState(state, allowed: allowed) } catch is UnsupportedOrientation {
            if allowLoss { return state }
            throw WorldError.invalid("No supported orientation for \(state.name) around \(axis.rawValue)")
        }
    }

    private func exactState(_ state: BlockState, allowed: [String: Set<String>]) throws -> BlockState {
        let horizontal = keepsUp
        var result: [String: String] = [:]
        for (key, original) in state.properties {
            let property = SpatialProperty(rawValue: key)
            if !keepsVertical, property == .facing,
                allowed[key]?.isSuperset(of: ["up", "down", "north", "south", "east", "west"]) != true
            {
                throw UnsupportedOrientation.state
            }
            let directionKey = BlockDirection(rawValue: key)
            let target = directionKey.map { direction($0).rawValue } ?? key
            let value = try transformedValue(original, property: property, horizontal: horizontal, state: state)
            if !allowed.isEmpty, property != nil || directionKey != nil, allowed[target]?.contains(value) != true {
                throw UnsupportedOrientation.state
            }
            if property == .axis, let values = allowed[target], !values.contains(value) {
                throw UnsupportedOrientation.state
            }
            if !keepsVertical && (property != nil || directionKey != nil) && property != .axis {
                guard allowed[target]?.contains(value) == true else {
                    throw UnsupportedOrientation.state
                }
            }
            result[target] = value
        }
        return BlockState(name: state.name, properties: result)
    }

    private func transformedValue(_ value: String, property: SpatialProperty?, horizontal: Bool, state: BlockState) throws -> String {
        switch property {
        case .facing, .verticalDirection:
            guard let direction = BlockDirection(rawValue: value) else { throw WorldError.invalid("Unsupported block direction: \(value)") }
            let turned = self.direction(direction)
            if property == .verticalDirection, turned != .up, turned != .down {
                throw UnsupportedOrientation.state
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
            guard let rotation = BlockRotation(value) else { throw WorldError.invalid("Invalid block rotation") }
            guard keepsVertical else { throw UnsupportedOrientation.state }
            return String(rotation.transformed(by: self))
        case .shape:
            if let stair = StairShape(rawValue: value) {
                guard keepsVertical else { throw UnsupportedOrientation.state }
                return horizontalMirror ? stair.mirrored.rawValue : value
            }
            guard horizontal else { throw UnsupportedOrientation.state }
            if let rail = RailShape(rawValue: value) { return rail.transformed(by: self).rawValue }
            return value
        case .hinge, .type:
            if keepsVertical && horizontalMirror, let handedness = Handedness(rawValue: value) { return handedness.opposite.rawValue }
            if horizontal { return value }
            if let placement = VerticalPlacement(rawValue: value) { return try vertical(placement, state: state).rawValue }
            return value
        case .half, .face, .attachment:
            guard keepsVertical else { throw UnsupportedOrientation.state }
            if horizontal { return value }
            if let placement = VerticalPlacement(rawValue: value) { return try vertical(placement, state: state).rawValue }
            return value
        case .hanging:
            guard value == "true" || value == "false" else { throw WorldError.invalid("Invalid hanging orientation: \(state.name)") }
            if horizontal { return value }
            let placement: VerticalPlacement = value == "true" ? .ceiling : .floor
            return try vertical(placement, state: state) == .ceiling ? "true" : "false"
        case nil: return value
        }
    }

    private func vertical(_ placement: VerticalPlacement, state: BlockState) throws -> VerticalPlacement {
        let up = vector(SIMD3(0, 1, 0))
        guard abs(up.y) == 1 else { throw UnsupportedOrientation.state }
        return up.y < 0 ? placement.opposite : placement
    }
}
