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
