import Foundation

package enum BlockDirection: String, CaseIterable, Sendable {
    case north, south, east, west, up, down

    package static let faces: [Self] = [.west, .east, .down, .up, .north, .south]
    package static let horizontal: [Self] = [.north, .south, .east, .west]

    package var faceIndex: Int {
        switch self {
        case .west: 0
        case .east: 1
        case .down: 2
        case .up: 3
        case .north: 4
        case .south: 5
        }
    }

    package init?(faceIndex: Int) {
        switch faceIndex {
        case 0: self = .west
        case 1: self = .east
        case 2: self = .down
        case 3: self = .up
        case 4: self = .north
        case 5: self = .south
        default: return nil
        }
    }

    package var minecraftOrdinal: Int {
        switch self {
        case .down: 0
        case .up: 1
        case .north: 2
        case .south: 3
        case .west: 4
        case .east: 5
        }
    }

    package init?(minecraftOrdinal: Int) {
        switch minecraftOrdinal {
        case 0: self = .down
        case 1: self = .up
        case 2: self = .north
        case 3: self = .south
        case 4: self = .west
        case 5: self = .east
        default: return nil
        }
    }

    package init?(vector: SIMD3<Int>) {
        switch (vector.x, vector.y, vector.z) {
        case (-1, 0, 0): self = .west
        case (1, 0, 0): self = .east
        case (0, -1, 0): self = .down
        case (0, 1, 0): self = .up
        case (0, 0, -1): self = .north
        case (0, 0, 1): self = .south
        default: return nil
        }
    }

    package var quarterTurnsFromNorth: Int? {
        switch self {
        case .north: 0
        case .east: 1
        case .south: 2
        case .west: 3
        case .up, .down: nil
        }
    }

    package func rotatedY(_ quarterTurns: Int) -> Self {
        guard let current = quarterTurnsFromNorth else { return self }
        switch (current + quarterTurns % 4 + 4) % 4 {
        case 0: return .north
        case 1: return .east
        case 2: return .south
        default: return .west
        }
    }

    package var vector: SIMD3<Int> {
        switch self {
        case .east: SIMD3(1, 0, 0)
        case .west: SIMD3(-1, 0, 0)
        case .up: SIMD3(0, 1, 0)
        case .down: SIMD3(0, -1, 0)
        case .south: SIMD3(0, 0, 1)
        case .north: SIMD3(0, 0, -1)
        }
    }
    package var opposite: Self {
        switch self {
        case .east: .west
        case .west: .east
        case .up: .down
        case .down: .up
        case .south: .north
        case .north: .south
        }
    }
}
