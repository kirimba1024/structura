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
    let approximateStates: [String]
    var approximateTypes: Int { approximateStates.count }
    let products: TerrainProductStatistics
    let detailedReadyMilliseconds: Double?
    let completeRadiusMilliseconds: Double?
    let errors: [String]
}

actor TerrainCoordinator {
    private let products: TerrainProducts
    private let renderer: any TerrainDestination
    private var radius: Int
    private var farRadius: Int
    private var levels: [ColumnAddress: Int] = [:]
    private var installedLevels: [ColumnAddress: Int] = [:]
    private let publish: @MainActor @Sendable (StreamingStatus) -> Void
    private var center: ColumnAddress?
    private var revision: UInt64 = 0
    private var desired = Set<ColumnAddress>()
    private var retained = Set<ColumnAddress>()
    private var documentView: DocumentView
    private var editRevision: UInt64
    private var requested: [ColumnAddress] = []
    private var pending: [ColumnAddress] = []
    private let startedAt = CACurrentMediaTime()
    private var detailedReadyMilliseconds: Double?
    private var completeRadiusMilliseconds: Double?
    private var active: [ColumnAddress: Task<Void,Never>] = [:]
    private var settledRevision: UInt64 = 0
    private var complete = Set<ColumnAddress>()
    private var missing = Set<ColumnAddress>()
    private var failures: [ColumnAddress: String] = [:]
    private var approximations = Set<String>()
    private var stopped = false
    private var dirty: [ColumnAddress: UInt64] = [:]
    private var required: [ColumnAddress: UInt64] = [:]
    private var rebuilding: Task<Void,Never>?
    private var rebuildFailed = false
    private var meshMilliseconds = 0.0
    private var lastStatus = 0.0

    init(world: URL, materials: MaterialLibrary, renderer: any TerrainDestination, radius: Int,farRadius: Int? = nil,cache: TerrainCache? = nil,store: WorldStore? = nil,documentView: DocumentView = DocumentView(),
         publish: @escaping @MainActor @Sendable (StreamingStatus) -> Void) {
        products = TerrainProducts(world: world,materials: materials,cache: cache,store: store); self.renderer = renderer
        self.radius = radius; self.farRadius = max(radius,farRadius ?? radius); self.publish = publish
        self.documentView = documentView; editRevision = documentView.revision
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
        requested = Self.addresses(around: SIMD3(Double(newCenter.x*16+8),position.y,Double(newCenter.z*16+8)),radius: farRadius)
        levels = Dictionary(uniqueKeysWithValues: requested.map { address in
            let dx = max(0,abs(address.x-newCenter.x)*16-16), dz = max(0,abs(address.z-newCenter.z)*16-16)
            let distance = sqrt(Double(dx*dx+dz*dz))
            let level = distance <= Double(radius) ? 0 : distance <= Double(radius*2) ? 1 : distance <= Double(radius*4) ? 2 : 3
            return (address,level)
        })
        desired = Set(requested)
        pending = requested.reversed()
        retained = Set(Self.addresses(around: position,radius: farRadius+32)).union(desired)
        installedLevels = installedLevels.filter { retained.contains($0.key) }
        complete.formIntersection(retained); missing.formIntersection(retained)
        failures = failures.filter { retained.contains($0.key) }
        for (address,task) in active where !desired.contains(address) { task.cancel() }
        let resident = await renderer.retain(retained,revision: request)
        guard request == revision, !stopped else { return }
        complete.formUnion(resident.subtracting(dirty.keys))
        complete = complete.filter { levels[$0] == nil || installedLevels[$0] == levels[$0] }
        settledRevision = request
        pump()
        await report(force: true)
    }

    func configure(radius: Int,farRadius: Int,position: SIMD3<Double>) async {
        guard radius != self.radius || max(radius,farRadius) != self.farRadius else { return }
        self.radius = radius; self.farRadius = max(radius,farRadius)
        center = nil
        await update(position: position)
    }

    func stop() {
        stopped = true
        for task in active.values { task.cancel() }
        rebuilding?.cancel()
    }

    func finish() async {
        stop()
        for task in Array(active.values) { await task.value }
        await rebuilding?.value
        await products.finish()
    }

    func invalidate(_ change: DocumentChange) async {
        guard !stopped, !change.affected.isEmpty else { return }
        editRevision = max(editRevision,change.revision)
        for address in change.affected {
            required[address] = max(required[address,default: 0],change.revision)
            dirty[address] = required[address]
            active[address]?.cancel()
            failures[address] = nil
        }
        complete.subtract(change.affected); missing.subtract(change.affected)
        rebuildFailed = false
        await renderer.invalidate(change.affected,documentRevision: change.revision)
        if change.revision > documentView.revision { documentView = change.view }
        pump()
        await report(force: true)
    }

    func retry() async {
        failures.removeAll(); rebuildFailed = false; pending = requested.reversed()
        pump(); await report(force: true)
    }

    private func rebuild(_ addresses: Set<ColumnAddress>) async {
        defer { rebuilding = nil; pump() }
        do {
            let view = documentView, products = products, levels = levels
            let ordered = addresses.sorted()
            let packets = try await withThrowingTaskGroup(of: PreparedTerrain?.self) { group in
                var next = 0, result: [PreparedTerrain] = []
                func enqueue() {
                    guard next < ordered.count else { return }
                    let address = ordered[next]; next += 1
                    group.addTask { try await products.prepare(address,using: view,level: levels[address,default: 0]) }
                }
                for _ in 0..<min(4,ordered.count) { enqueue() }
                while let packet = try await group.next() {
                    if let packet { result.append(packet) }
                    enqueue()
                }
                return result
            }
            try Task.checkCancellation()
            guard !stopped else { return }
            let accepted = try await renderer.install(packets.map(\.packet),documentRevision: view.revision)
            guard !stopped, accepted != nil else { return }
            let present = Set(packets.map(\.packet.address))
            for packet in packets { installedLevels[packet.packet.address] = packet.packet.level }
            for address in addresses where required[address,default: 0] <= view.revision {
                dirty[address] = nil
                if desired.contains(address) {
                    if present.contains(address) { if installedLevels[address] == self.levels[address] { complete.insert(address) } } else { missing.insert(address) }
                }
            }
            meshMilliseconds += packets.reduce(0) { $0+$1.meshMilliseconds }
            await report(force: true)
        } catch is CancellationError {
        } catch {
            guard !stopped else { return }
            rebuildFailed = true
            if let address = addresses.sorted().first { failures[address] = error.localizedDescription }
            await report(force: true)
        }
    }

    private func wants(_ address: ColumnAddress) -> Bool {
        !stopped && !Task.isCancelled && desired.contains(address)
    }

    private func pump() {
        guard !stopped, settledRevision == revision, documentView.revision == editRevision else { return }
        if rebuilding == nil, !rebuildFailed {
            let group = Set(dirty.keys).intersection(retained)
            if !group.isEmpty { rebuilding = Task { await rebuild(group) } }
        }
        guard rebuilding == nil else { return }
        while active.count < 4,let address = pending.popLast() {
            if active[address] == nil && dirty[address] == nil && !complete.contains(address) && !missing.contains(address) && failures[address] == nil {
                active[address] = Task { await prepare(address) }
            }
        }
    }

    private func prepare(_ address: ColumnAddress) async {
        defer {
            active[address] = nil
            if !stopped,desired.contains(address),!complete.contains(address),!missing.contains(address),failures[address] == nil,dirty[address] == nil {
                pending.append(address)
            }
            pump()
        }
        do {
            guard wants(address) else { return }
            let level = levels[address,default: 0]
            let prepared = try await products.prepare(address,using: documentView,level: level)
            guard levels[address] == level else { return }
            guard wants(address) else { return }
            if let prepared {
                let packet = prepared.packet
                let accepted = try await renderer.install([packet],documentRevision: prepared.documentRevision)
                guard wants(address), accepted == revision, prepared.documentRevision >= required[address,default: 0], dirty[address] == nil else { return }
                installedLevels[address] = packet.level
                if levels[address] == packet.level { complete.insert(address) }
                approximations.formUnion(packet.approximateStates)
                meshMilliseconds += prepared.meshMilliseconds
            } else { missing.insert(address) }
            await report(force: active.count == 1)
        } catch is CancellationError {
        } catch {
            guard wants(address), dirty[address] == nil else { return }
            failures[address] = error.localizedDescription
            await report(force: true)
        }
    }

    private func report(force: Bool = false) async {
        let now = CACurrentMediaTime()
        if detailedReadyMilliseconds == nil,!desired.isEmpty,levels.filter({ $0.value == 0 }).allSatisfy({ complete.contains($0.key) || missing.contains($0.key) }) {
            detailedReadyMilliseconds = (now-startedAt)*1000
        }
        if completeRadiusMilliseconds == nil,!desired.isEmpty,desired.isSubset(of: complete.union(missing)) {
            completeRadiusMilliseconds = (now-startedAt)*1000
        }
        guard force || now-lastStatus >= 0.2 else { return }
        lastStatus = now
        let request = revision, status = await statistics()
        guard !stopped, request == revision else { return }
        await publish(status)
    }

    func statistics() async -> StreamingStatus {
        let source = await products.statistics()
        return StreamingStatus(loaded: complete.intersection(desired).count,requested: desired.count,
                               missing: missing.intersection(desired).count,active: active.count+(rebuilding == nil ? 0 : 1),readCount: source.sourceReads,reuseCount: source.sourceReuse,
                               meshMilliseconds: meshMilliseconds,cpuBytes: source.sourceBytes,approximateStates: approximations.sorted(),products: source,detailedReadyMilliseconds: detailedReadyMilliseconds,completeRadiusMilliseconds: completeRadiusMilliseconds,
                               errors: requested.compactMap { address in failures[address].map { "\(address.x), \(address.z): \($0)" } }.prefix(12).map { $0 })
    }
}
