import Foundation
import Minecraft
import WorldModel

package struct AtlasFootprint: Codable, Equatable, Sendable {
    package let bounds: [Int]
    package let origin: [Int]
    package let step: Int
    package let width: Int
    package let height: Int
    package let density: Data
    package let columns: Int

    package init(catalog: AtlasCatalog, check: () throws -> Void = {}) throws {
        let bounds = catalog.bounds
        guard bounds.count == 4, bounds.allSatisfy({ WorldLimits.horizontal.contains($0) }), bounds[0] <= bounds[2], bounds[1] <= bounds[3]
        else { throw WorldError.invalid("Invalid saved chunk footprint bounds") }
        let lowX = floorDiv(bounds[0], 16)
        let lowZ = floorDiv(bounds[1], 16)
        let highX = floorDiv(bounds[2], 16)
        let highZ = floorDiv(bounds[3], 16)
        var span = 1
        while floorDiv(highX, span) - floorDiv(lowX, span) + 1 > 128 || floorDiv(highZ, span) - floorDiv(lowZ, span) + 1 > 128 { span *= 2 }
        let x = floorDiv(lowX, span) * span
        let z = floorDiv(lowZ, span) * span
        let width = (highX - x) / span + 1
        let height = (highZ - z) / span + 1
        var counts = [Int](repeating: 0, count: width * height)
        var visited = 0
        for job in catalog.jobs {
            for address in job.columns {
                if visited & 1023 == 0 { try check() }
                counts[(address.x - x) / span + (address.z - z) / span * width] += 1
                visited += 1
            }
        }
        self.bounds = bounds
        origin = [x * 16, z * 16]
        step = span * 16
        self.width = width
        self.height = height
        density = Data(counts.map { $0 == 0 ? 0 : UInt8(max(1, min(255, $0 * 255 / (span * span)))) })
        columns = visited
        try validate()
    }

    package func validate() throws {
        guard bounds.count == 4, bounds.allSatisfy({ WorldLimits.horizontal.contains($0) }), bounds[0] <= bounds[2], bounds[1] <= bounds[3],
            origin.count == 2, origin.allSatisfy({ (-31_000_000...31_000_000).contains($0) }),
            step >= 16, step <= 1 << 20, step.nonzeroBitCount == 1,
            (1...128).contains(width), (1...128).contains(height), density.count == width * height,
            (1...2_000_000).contains(columns)
        else { throw WorldError.invalid("Invalid saved chunk footprint") }
    }
}
