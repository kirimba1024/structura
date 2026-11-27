import Assets
import Concurrency
import Document
import Foundation
import MapsCore
import Meshing
import Observation
import Voxel
import WorldModel

@MainActor @Observable final class CameraEnvironment {
    @ObservationIgnored private var document: WorldDocument?
    @ObservationIgnored private var colors: BiomeColors?
    @ObservationIgnored private var columns: [ColumnAddress: (revision: UInt64, value: ChunkColumn)] = [:]
    @ObservationIgnored private var requested: ColumnAddress?
    @ObservationIgnored private var documentRevision: UInt64 = 0
    @ObservationIgnored private var retryAt = 0.0
    private let work = LatestTask()
    private(set) var revision: UInt64 = 0

    func connect(_ document: WorldDocument?, colors: BiomeColors? = nil) {
        work.cancel()
        self.document = document
        self.colors = colors
        columns = [:]
        requested = nil
        retryAt = 0
        documentRevision = 0
        revision &+= 1
    }

    func fog(for camera: CameraSnapshot, revision: UInt64, enabled: Bool, water: Bool = true, lava: Bool = true) -> SIMD4<Float> {
        guard let document else {
            if work.running {
                work.cancel()
                requested = nil
            }
            return .zero
        }
        if documentRevision != revision {
            work.cancel()
            requested = nil
            documentRevision = revision
        }
        let probes = FluidImmersion.probes(camera).map { probe in
            (probe.position, probe.kind, BlockPosition(x: Int(floor(probe.position.x)), y: Int(floor(probe.position.y)), z: Int(floor(probe.position.z))))
        }
        let point = probes[0].2
        let x = point.x & 15
        let z = point.z & 15
        let dx = x < 2 ? -1 : x > 13 ? 1 : 0
        let dz = z < 2 ? -1 : z > 13 ? 1 : 0
        var needed: [ColumnAddress] = []
        for address in probes.map({ $0.2.column }) + [point.column.offset(dx, 0), point.column.offset(0, dz), point.column.offset(dx, dz)] {
            if !needed.contains(address) { needed.append(address) }
        }
        if let address = needed.first(where: { columns[$0]?.revision != revision }) {
            let now = ProcessInfo.processInfo.systemUptime
            if requested != address || !work.running && now >= retryAt {
                requested = address
                columns = columns.filter { needed.contains($0.key) }
                work.start { [weak self] ticket in
                    let column = try? await document.column(address)
                    guard let self, work.accepts(ticket), self.document === document, documentRevision == revision else { return }
                    if let column {
                        columns[address] = (revision, column)
                        self.revision &+= 1
                    }
                    retryAt = ProcessInfo.processInfo.systemUptime + 0.25
                }
            }
        }
        for (position, kind, point) in probes {
            guard let column = columns[point.column]?.value else { continue }
            let sample = FluidImmersion.sample(point, column: column, colors: colors)
            if sample.kind == kind && sample.contains(position) {
                return enabled && (kind == 2 ? lava : water) ? sample.fog : .zero
            }
        }
        return .zero
    }

    func biome(at position: SIMD3<Double>) -> String? {
        let point = BlockPosition(x: Int(floor(position.x)), y: Int(floor(position.y)), z: Int(floor(position.z)))
        guard let column = columns[point.column]?.value, let biomes = column.biomes else { return nil }
        let section = min(biomes.keys.max() ?? point.section, max(biomes.keys.min() ?? point.section, point.section))
        return biomes[section]?.name(point.x, point.y, point.z)
    }

    func waitUntilIdle() async { await work.wait() }
}
