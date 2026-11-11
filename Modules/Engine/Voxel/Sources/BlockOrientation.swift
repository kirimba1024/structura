import Foundation
import WorldModel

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
    case innerLeft = "inner_left"
    case innerRight = "inner_right"
    case outerLeft = "outer_left"
    case outerRight = "outer_right"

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
    case northSouth = "north_south"
    case eastWest = "east_west"
    case ascendingEast = "ascending_east"
    case ascendingWest = "ascending_west"
    case ascendingNorth = "ascending_north"
    case ascendingSouth = "ascending_south"
    case southEast = "south_east"
    case southWest = "south_west"
    case northWest = "north_west"
    case northEast = "north_east"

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
            switch transform.direction(direction) {
            case .east: return .ascendingEast
            case .west: return .ascendingWest
            case .north: return .ascendingNorth
            default: return .ascendingSouth
            }
        default:
            let directions = Set(rawValue.split(separator: "_").compactMap { BlockDirection(rawValue: String($0)) }.map { transform.direction($0) })
            return Self.allCases.first { shape in
                Set(shape.rawValue.split(separator: "_").compactMap { BlockDirection(rawValue: String($0)) }) == directions
            }!
        }
    }
}

package struct BlockRotation: Sendable {
    package let step: Int
    package init?(_ value: String) {
        guard let step = Int(value), (0..<16).contains(step) else { return nil }
        self.step = step
    }
    package func transformed(by transform: BlockTransform) -> Int {
        let rotated: Int
        if !transform.mirror { rotated = step + 4 } else if transform.axis == .x { rotated = -step } else { rotated = 8 - step }
        return (rotated % 16 + 16) % 16
    }
}

package enum SpatialProperty: String, Sendable {
    case facing, axis, rotation, orientation, shape, hinge, type, half, face, attachment, hanging
    case verticalDirection = "vertical_direction"
}
