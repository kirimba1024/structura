import Foundation

package enum BlockDirection: String, CaseIterable, Sendable {
    case north, south, east, west, up, down

    package var vector: SIMD3<Int> {
        switch self {
        case .east: SIMD3(1,0,0)
        case .west: SIMD3(-1,0,0)
        case .up: SIMD3(0,1,0)
        case .down: SIMD3(0,-1,0)
        case .south: SIMD3(0,0,1)
        case .north: SIMD3(0,0,-1)
        }
    }

    package func transformed(by transform: BlockTransform) -> Self {
        let result = transform.vector(vector)
        return Self.allCases.first { $0.vector == result }!
    }
}

package enum Handedness: String, Sendable {
    case left, right
    package var opposite: Self { self == .left ? .right : .left }
}

package enum VerticalPlacement: String, Sendable {
    case top, bottom, upper, lower, floor, ceiling
    package var opposite: Self {
        switch self {
        case .top: .bottom
        case .bottom: .top
        case .upper: .lower
        case .lower: .upper
        case .floor: .ceiling
        case .ceiling: .floor
        }
    }
}

package enum StairShape: String, CaseIterable, Sendable {
    case straight
    case innerLeft = "inner_left", innerRight = "inner_right"
    case outerLeft = "outer_left", outerRight = "outer_right"

    package var mirrored: Self {
        switch self {
        case .straight: .straight
        case .innerLeft: .innerRight
        case .innerRight: .innerLeft
        case .outerLeft: .outerRight
        case .outerRight: .outerLeft
        }
    }
}

package enum RailShape: String, CaseIterable, Sendable {
    case northSouth = "north_south", eastWest = "east_west"
    case ascendingEast = "ascending_east", ascendingWest = "ascending_west"
    case ascendingNorth = "ascending_north", ascendingSouth = "ascending_south"
    case southEast = "south_east", southWest = "south_west"
    case northWest = "north_west", northEast = "north_east"

    package func transformed(by transform: BlockTransform) -> Self {
        switch self {
        case .ascendingEast, .ascendingWest, .ascendingNorth, .ascendingSouth:
            let direction: BlockDirection
            switch self {
            case .ascendingEast: direction = .east
            case .ascendingWest: direction = .west
            case .ascendingNorth: direction = .north
            default: direction = .south
            }
            switch direction.transformed(by: transform) {
            case .east: return .ascendingEast
            case .west: return .ascendingWest
            case .north: return .ascendingNorth
            default: return .ascendingSouth
            }
        default:
            let directions = Set(rawValue.split(separator: "_").compactMap { BlockDirection(rawValue: String($0)) }.map { $0.transformed(by: transform) })
            return Self.allCases.first { shape in
                Set(shape.rawValue.split(separator: "_").compactMap { BlockDirection(rawValue: String($0)) }) == directions
            }!
        }
    }
}

package struct BlockRotation: Sendable {
    package let step: Int
    package init?(_ value: String) {
        guard let step = Int(value),(0..<16).contains(step) else { return nil }
        self.step = step
    }
    package func transformed(by transform: BlockTransform) -> Int {
        let rotated: Int
        if !transform.mirror { rotated = step+4 }
        else if transform.axis == .x { rotated = -step }
        else { rotated = 8-step }
        return (rotated%16+16)%16
    }
}

package enum SpatialProperty: String, Sendable {
    case facing, axis, rotation, orientation, shape, hinge, type, half, face, attachment
}
