import Foundation

package struct VoxelSupport: Sendable {
    package static let connectivity = 26
    package static let definition = "26 touching neighbors; support reaches the lowest occupied layer"
    package let occupied: Int
    package let supported: Int
    package var floating: Int { occupied - supported }
    package var floatingShare: Double { occupied == 0 ? 0 : Double(floating) / Double(occupied) }

    package static func measure(
        _ solid: [Bool], size: SIMD3<Int>, components: VoxelComponents.Labeling? = nil,
        check: @Sendable () throws -> Void = {}
    ) rethrows -> Self {
        try check()
        let components = try components ?? VoxelComponents.label(solid, size: size, connectivity: connectivity, check: check)
        guard let first = solid.firstIndex(of: true) else { return Self(occupied: 0, supported: 0) }
        let plane = size.x * size.z
        let start = first / plane * plane
        var touching = Set<Int32>()
        for i in start..<(start + plane) {
            if i & 4095 == 0 { try check() }
            if solid[i] { touching.insert(components.labels[i]) }
        }
        return Self(occupied: components.sizes.reduce(0, +), supported: touching.reduce(0) { $0 + components.sizes[Int($1) - 1] })
    }
}
