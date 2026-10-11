import Voxel
import Meshing
import MapsCore
import Assets
import WorldFiles
import Streaming
import Concurrency
import WorldModel
import Foundation
import QuartzCore

struct TerrainBenchmark {
    static func run(_ options: LaunchOptions) async throws {
        guard let input = options.world else { throw WorldError.invalid("--benchmark requires --world") }
        let start = CACurrentMediaTime(), worker = WorkPool(name: "Benchmark",count: 2)
        let world = try await worker.run { try WorldDirectory(input).dimension.storage }
        let (location,materials) = try await worker.run { (try AnvilReader(world: world).location(),try MaterialLibrary.load(from: options.assetURL())) }
        let setup = CACurrentMediaTime()-start, products = TerrainProducts(world: world,materials: materials,cache: options.cacheDirectory.map { TerrainCache(directory: $0) })
        let addresses = Array(TerrainCoordinator.addresses(around: location.position,radius: TerrainRange.blocks).prefix(options.columns))
        var rows: [[String: Any]] = [], totalBytes = 0
        let terrainStart = CACurrentMediaTime()
        try await withThrowingTaskGroup(of: PreparedTerrain?.self) { group in
            var next = 0
            func enqueue() {
                guard next < addresses.count else { return }
                let address = addresses[next]; next += 1
                group.addTask { try await products.prepare(address) }
            }
            for _ in 0..<min(4,addresses.count) { enqueue() }
            while let prepared = try await group.next() {
                if let prepared {
                    let packet = prepared.packet,address = packet.address
                    totalBytes += packet.byteCount
                    rows.append(["x":address.x,"z":address.z,"read_ms":prepared.readMilliseconds,"mesh_ms":prepared.meshMilliseconds,
                                 "reused":prepared.reused,"simplified_states":packet.approximateStates.sorted(),"quads":packet.opaque.count+packet.translucent.count,"bytes":packet.byteCount,"source_crc32":packet.sourceFingerprint,
                                 "terrain_elapsed_ms":(CACurrentMediaTime()-terrainStart)*1000,"elapsed_ms":(CACurrentMediaTime()-start)*1000])
                }
                enqueue()
            }
        }
        let terrainMilliseconds = (CACurrentMediaTime()-terrainStart)*1000
        await products.finish()
        let counts = await products.statistics()
        let statistics = try JSONSerialization.jsonObject(with: JSONEncoder().encode(counts))
        let result: [String: Any] = ["scope":"CPU only; no GPU/presentation; native Swift", "world":world.path,"columns":rows,
                                   "setup_ms":setup*1000,"elapsed_ms":(CACurrentMediaTime()-start)*1000,"packet_bytes":totalBytes,
                                   "terrain_ms":terrainMilliseconds,"radius":TerrainRange.blocks,"terrain_detail":"exact","requested_columns":addresses.count,
                                   "model_templates":materials.models?.quads.count ?? 0,"block_definitions":materials.models?.rules.count ?? 0,"source_reads":counts.sourceReads,"cache_hits":counts.sourceReuse,"store_bytes":counts.sourceBytes,"products":statistics]
        let data = try JSONSerialization.data(withJSONObject: result,options: [.prettyPrinted,.sortedKeys])
        if let output = options.output { try data.write(to: output,options: .atomic) }
        else { FileHandle.standardOutput.write(data) }
    }
}
