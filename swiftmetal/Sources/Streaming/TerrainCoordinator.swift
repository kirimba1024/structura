import Foundation
import QuartzCore

struct StreamingStatus: Sendable {
    let loaded: Int
    let requested: Int
    let missing: Int
    let active: Int
    let readCount: Int
    let reuseCount: Int
    let meshMilliseconds: Double
    let cpuBytes: Int
    let approximateTypes: Int
    let errors: [String]
}

actor TerrainCoordinator {
    private let store: WorldStore
    private let cpu = WorkPool(name: "Terrain computation", count: 2)
    private let materials: MaterialLibrary
    private let renderer: any TerrainDestination
    private let radius: Int
    private let publish: @MainActor @Sendable (StreamingStatus) -> Void
    private var center: ColumnAddress?
    private var revision: UInt64 = 0
    private var desired = Set<ColumnAddress>()
    private var requested: [ColumnAddress] = []
    private var active: [ColumnAddress: Task<Void,Never>] = [:]
    private var settledRevision: UInt64 = 0
    private var complete = Set<ColumnAddress>()
    private var missing = Set<ColumnAddress>()
    private var failures: [ColumnAddress: String] = [:]
    private var approximations = Set<String>()
    private var stopped = false
    private var meshMilliseconds = 0.0
    private var lastStatus = 0.0

    init(world: URL, materials: MaterialLibrary, renderer: any TerrainDestination, radius: Int,
         publish: @escaping @MainActor @Sendable (StreamingStatus) -> Void) {
        store = WorldStore(world: world); self.materials = materials; self.renderer = renderer
        self.radius = radius; self.publish = publish
    }

    static func addresses(around position: SIMD3<Double>, radius: Int) -> [ColumnAddress] {
        let cx = Int(floor(position.x/16)), cz = Int(floor(position.z/16)), r = (radius+15)/16
        var result: [ColumnAddress] = []
        for z in (cz-r)...(cz+r) { for x in (cx-r)...(cx+r) {
            let dx = max(abs(Double(x*16+8)-position.x)-8,0), dz = max(abs(Double(z*16+8)-position.z)-8,0)
            if dx*dx+dz*dz <= Double(radius*radius) { result.append(ColumnAddress(x: x,z: z)) }
        } }
        func distance(_ a: ColumnAddress) -> Double {
            pow(Double(a.x*16+8)-position.x,2)+pow(Double(a.z*16+8)-position.z,2)
        }
        return result.sorted { let a=distance($0),b=distance($1); return a == b ? $0 < $1 : a < b }
    }

    func update(position: SIMD3<Double>) async {
        guard !stopped else { return }
        let newCenter = ColumnAddress(x: Int(floor(position.x/16)),z: Int(floor(position.z/16)))
        guard newCenter != center else { return }
        center = newCenter
        revision &+= 1
        let request = revision
        requested = Self.addresses(around: SIMD3(Double(newCenter.x*16+8),position.y,Double(newCenter.z*16+8)),radius: radius)
        desired = Set(requested)
        let retained = Set(Self.addresses(around: position,radius: radius+32)).union(desired)
        complete.formIntersection(retained); missing.formIntersection(retained)
        failures = failures.filter { retained.contains($0.key) }
        for (address,task) in active where !desired.contains(address) { task.cancel() }
        let resident = await renderer.retain(retained,revision: request)
        guard request == revision, !stopped else { return }
        complete.formUnion(resident)
        settledRevision = request
        pump()
        await report(force: true)
    }

    func stop() {
        stopped = true
        for task in active.values { task.cancel() }
    }

    private func wants(_ address: ColumnAddress) -> Bool {
        !stopped && !Task.isCancelled && desired.contains(address)
    }

    private func pump() {
        guard !stopped, settledRevision == revision else { return }
        for address in requested {
            guard active.count < 4 else { break }
            if active[address] == nil && !complete.contains(address) && !missing.contains(address) && failures[address] == nil {
                active[address] = Task { await prepare(address) }
            }
        }
    }

    private func prepare(_ address: ColumnAddress) async {
        defer { active[address] = nil; pump() }
        do {
            guard wants(address) else { return }
            let (column,neighbors) = try await store.neighborhood(address)
            guard wants(address) else { return }
            if let column {
                let material = materials, start = CACurrentMediaTime()
                let packet = try await cpu.run { TerrainMesher.build(column,neighbors: neighbors,materials: material) }
                let milliseconds = (CACurrentMediaTime()-start)*1000
                guard wants(address) else { return }
                let accepted = try await renderer.install(packet)
                guard wants(address), accepted == revision else { return }
                complete.insert(address)
                approximations.formUnion(packet.approximateStates)
                meshMilliseconds += milliseconds
            } else { missing.insert(address) }
            await report(force: active.count == 1)
        } catch is CancellationError {
        } catch {
            guard wants(address) else { return }
            failures[address] = error.localizedDescription
            await report(force: true)
        }
    }

    private func report(force: Bool = false) async {
        let now = CACurrentMediaTime()
        guard force || now-lastStatus >= 0.2 else { return }
        lastStatus = now
        let request = revision, status = await statistics()
        guard !stopped, request == revision else { return }
        await publish(status)
    }

    func statistics() async -> StreamingStatus {
        let source = await store.statistics()
        return StreamingStatus(loaded: complete.intersection(desired).count,requested: desired.count,
                               missing: missing.intersection(desired).count,active: active.count,readCount: source.reads,reuseCount: source.hits,
                               meshMilliseconds: meshMilliseconds,cpuBytes: source.bytes,approximateTypes: approximations.count,
                               errors: requested.compactMap { address in failures[address].map { "\(address.x), \(address.z): \($0)" } }.prefix(12).map { $0 })
    }
}
