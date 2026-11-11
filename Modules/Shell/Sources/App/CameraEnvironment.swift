import Assets
import Concurrency
import Document
import Foundation
import MapsCore
import Meshing
import Voxel
import WorldModel

@MainActor final class CameraEnvironment {
    private var document: WorldDocument?
    private var colors: BiomeColors?
    private var columns: [ColumnAddress: ChunkColumn] = [:]
    private var sample: FluidImmersion?
    private var requested: ColumnAddress?
    private var revision: UInt64 = 0
    private var retryAt = 0.0
    private let work = LatestTask()

    func connect(_ document: WorldDocument?, colors: BiomeColors? = nil) {
        work.cancel()
        self.document = document
        self.colors = colors
        columns = [:]
        sample = nil
        requested = nil
        retryAt = 0
    }

    func fog(at position: SIMD3<Double>, revision: UInt64, enabled: Bool, water: Bool = true, lava: Bool = true) -> SIMD4<Float> {
        guard let document else {
            if work.running {
                work.cancel()
                requested = nil
            }
            return .zero
        }
        if self.revision != revision {
            work.cancel()
            columns = [:]
            sample = nil
            requested = nil
            self.revision = revision
        }
        let point = BlockPosition(x: Int(floor(position.x)), y: Int(floor(position.y)), z: Int(floor(position.z)))
        if sample?.block != point {
            sample = columns[point.column].map { FluidImmersion.sample(point, column: $0, colors: colors) }
        }
        let x = point.x & 15
        let z = point.z & 15
        let dx = x < 2 ? -1 : x > 13 ? 1 : 0
        let dz = z < 2 ? -1 : z > 13 ? 1 : 0
        let needed = [point.column, point.column.offset(dx, 0), point.column.offset(0, dz), point.column.offset(dx, dz)]
        if let address = needed.first(where: { columns[$0] == nil }) {
            let now = ProcessInfo.processInfo.systemUptime
            if requested != address || !work.running && now >= retryAt {
                requested = address
                columns = columns.filter { abs($0.key.x - point.column.x) <= 1 && abs($0.key.z - point.column.z) <= 1 }
                work.start { [weak self] ticket in
                    let column = try? await document.column(address)
                    guard let self, work.accepts(ticket) else { return }
                    if let column { columns[address] = column }
                    retryAt = ProcessInfo.processInfo.systemUptime + 0.25
                }
            }
        }
        return enabled && (sample?.kind == 2 ? lava : water) && sample?.contains(position) == true ? sample!.fog : .zero
    }

    func biome(at position: SIMD3<Double>) -> String? {
        let point = BlockPosition(x: Int(floor(position.x)), y: Int(floor(position.y)), z: Int(floor(position.z)))
        guard let column = columns[point.column], let biomes = column.biomes else { return nil }
        let section = min(biomes.keys.max() ?? point.section, max(biomes.keys.min() ?? point.section, point.section))
        return biomes[section]?.name(point.x, point.y, point.z)
    }

    func waitUntilIdle() async { await work.wait() }
}
