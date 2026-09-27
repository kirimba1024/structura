import Foundation
import QuartzCore

struct TerrainBenchmark {
    static func run(_ options: LaunchOptions) async throws {
        guard let world = options.world else { throw WorldError.invalid("--benchmark requires --world") }
        let start = CACurrentMediaTime(), worker = WorkPool(name: "Benchmark",count: 2)
        let (location,materials) = try await worker.run { (try AnvilReader(world: world).location(),try MaterialLibrary.load(from: options.assetURL())) }
        let setup = CACurrentMediaTime()-start, store = WorldStore(world: world)
        let addresses = Array(TerrainCoordinator.addresses(around: location.position,radius: options.radius).prefix(options.columns))
        var rows: [[String: Any]] = [], totalBytes = 0
        for address in addresses {
            let began = CACurrentMediaTime()
            let (value,neighbors) = try await store.neighborhood(address)
            guard let column = value else { continue }
            let read = CACurrentMediaTime()-began, meshStart = CACurrentMediaTime()
            let packet = try await worker.run { TerrainMesher.build(column,neighbors: neighbors,materials: materials) }
            totalBytes += packet.byteCount
            rows.append(["x":address.x,"z":address.z,"read_ms":read*1000,"mesh_ms":(CACurrentMediaTime()-meshStart)*1000,
                         "quads":packet.opaque.count+packet.translucent.count,"bytes":packet.byteCount,"source_crc32":column.fingerprint,
                         "elapsed_ms":(CACurrentMediaTime()-start)*1000])
        }
        let counts = await store.statistics()
        let result: [String: Any] = ["scope":"CPU only; no GPU/presentation; native Swift", "world":world.path,"columns":rows,
                                   "setup_ms":setup*1000,"elapsed_ms":(CACurrentMediaTime()-start)*1000,"packet_bytes":totalBytes,
                                   "source_reads":counts.reads,"cache_hits":counts.hits,"store_bytes":counts.bytes]
        let data = try JSONSerialization.data(withJSONObject: result,options: [.prettyPrinted,.sortedKeys])
        if let output = options.output { try data.write(to: output,options: .atomic) }
        else { FileHandle.standardOutput.write(data) }
    }
}
