import Assets
import Document
import Foundation
import MapsCore
import Meshing
import QuartzCore
import WorldModel

package struct StreamingStatus: Sendable {
    package let center: ColumnAddress?
    package let loaded: Int
    package let requested: Int
    package let missing: Int
    package let failed: Int
    package let active: Int
    package let readCount: Int
    package let reuseCount: Int
    package let meshMilliseconds: Double
    package let cpuBytes: Int
    package let approximateStates: [String]
    package let products: TerrainProductStatistics
    package let completeRadiusMilliseconds: Double?
    package let errors: [String]
    package let issues: [String]
    package var processed: Int { loaded + missing + failed }
    package init(
        loaded: Int, requested: Int, missing: Int, active: Int, readCount: Int, reuseCount: Int, meshMilliseconds: Double, cpuBytes: Int,
        approximateStates: [String], products: TerrainProductStatistics, completeRadiusMilliseconds: Double?, errors: [String], issues: [String] = [],
        failed: Int = 0, center: ColumnAddress? = nil
    ) {
        self.center = center
        self.loaded = loaded
        self.requested = requested
        self.missing = missing
        self.failed = failed
        self.active = active
        self.readCount = readCount
        self.reuseCount = reuseCount
        self.meshMilliseconds = meshMilliseconds
        self.cpuBytes = cpuBytes
        self.approximateStates = approximateStates
        self.products = products
        self.completeRadiusMilliseconds = completeRadiusMilliseconds
        self.errors = errors
        self.issues = issues
    }
}

package actor TerrainCoordinator {
    private struct Rebuild {
        let task: Task<Void, Never>
        let addresses: Set<ColumnAddress>
        let revision: UInt64
        let previous: DocumentView?
    }
    private let products: TerrainProducts
    private let entityIndex = EntityColumnIndex()
    private let renderer: any TerrainDestination
    private let radius: Int
    private let publish: @MainActor @Sendable (StreamingStatus) -> Void
    private var center: ColumnAddress?
    private var revision: UInt64 = 0
    private var desired = Set<ColumnAddress>()
    private var retained = Set<ColumnAddress>()
    private var documentView: DocumentView
    private var previousView: DocumentView?
    private var editRevision: UInt64
    private(set) var requested: [ColumnAddress] = []
    private var pending: [ColumnAddress] = []
    private let startedAt = CACurrentMediaTime()
    private var completeRadiusMilliseconds: Double?
    private var active: [ColumnAddress: Task<Void, Never>] = [:]
    private var settledRevision: UInt64 = 0
    private var complete = Set<ColumnAddress>()
    private var missing = Set<ColumnAddress>()
    private var failures: [ColumnAddress: String] = [:]
    private var approximations = Set<String>()
    private var sourceIssues: [ColumnAddress: Set<String>] = [:]
    private var stopped = false
    private var suspended = false
    private var dirty: [ColumnAddress: UInt64] = [:]
    private var required: [ColumnAddress: UInt64] = [:]
    private var rebuilding: Rebuild?
    private var rebuildFailed = false
    private var meshMilliseconds = 0.0
    private var lastStatus = 0.0

    package init(
        world: URL, materials: MaterialLibrary, renderer: any TerrainDestination, radius: Int = TerrainRange.blocks, cache: TerrainCache? = nil,
        store: WorldStore? = nil, documentView: DocumentView = DocumentView(),
        publish: @escaping @MainActor @Sendable (StreamingStatus) -> Void
    ) {
        products = TerrainProducts(world: world, materials: materials, cache: cache, store: store)
        self.renderer = renderer
        self.radius = radius
        self.publish = publish
        self.documentView = documentView
        editRevision = documentView.revision
    }

    package static func center(at position: SIMD3<Double>) -> ColumnAddress {
        ColumnAddress(x: Int(floor(position.x / 16)), z: Int(floor(position.z / 16)))
    }

    private static func coveredAddresses(around position: SIMD3<Double>, radius: Int) -> [ColumnAddress] {
        let center = center(at: position)
        let cx = center.x
        let cz = center.z
        let r = (radius + 15) / 16
        var result: [ColumnAddress] = []
        for z in (cz - r)...(cz + r) {
            for x in (cx - r)...(cx + r) {
                let dx = max(abs(Double(x * 16 + 8) - position.x) - 8, 0)
                let dz = max(abs(Double(z * 16 + 8) - position.z) - 8, 0)
                if dx * dx + dz * dz <= Double(radius * radius) { result.append(ColumnAddress(x: x, z: z)) }
            }
        }
        return result
    }

    package static func addresses(around position: SIMD3<Double>, radius: Int) -> [ColumnAddress] {
        func distance(_ a: ColumnAddress) -> Double {
            pow(Double(a.x * 16 + 8) - position.x, 2) + pow(Double(a.z * 16 + 8) - position.z, 2)
        }
        return coveredAddresses(around: position, radius: radius).sorted {
            let a = distance($0)
            let b = distance($1)
            return a == b ? $0 < $1 : a < b
        }
    }

    package func update(position: SIMD3<Double>) async {
        guard !stopped, !suspended else { return }
        let newCenter = Self.center(at: position)
        let previous = center
        guard newCenter != previous else { return }
        center = newCenter
        revision &+= 1
        let request = revision
        if let previous {
            let dx = newCenter.x - previous.x
            let dz = newCenter.z - previous.z
            requested = requested.map { $0.offset(dx, dz) }
        } else {
            requested = Self.addresses(around: SIMD3(Double(newCenter.x * 16 + 8), position.y, Double(newCenter.z * 16 + 8)), radius: radius)
        }
        desired = Set(requested)
        pending = requested.reversed()
        retained = Set(Self.coveredAddresses(around: position, radius: radius + 32)).union(desired)
        entityIndex.retain(retained)
        complete.formIntersection(retained)
        missing.formIntersection(retained)
        failures = failures.filter { retained.contains($0.key) }
        sourceIssues = sourceIssues.filter { retained.contains($0.key) }
        for (address, task) in active where !desired.contains(address) { task.cancel() }
        if let rebuilding, rebuilding.addresses.isDisjoint(with: retained) { rebuilding.task.cancel() }
        let resident = await renderer.retain(retained, revision: request)
        guard request == revision, !stopped else { return }
        complete.formUnion(resident.subtracting(dirty.keys))
        settledRevision = request
        pump()
        await report(force: true)
    }

    package func stop() {
        stopped = true
        entityIndex.stop()
        for task in active.values { task.cancel() }
        rebuilding?.task.cancel()
    }

    package func setSuspended(_ value: Bool) async {
        guard !stopped, !Task.isCancelled, suspended != value else { return }
        suspended = value
        if value {
            for task in active.values { task.cancel() }
            rebuilding?.task.cancel()
        } else {
            pending = requested.reversed()
            pump()
        }
        await report(force: true)
    }

    package func finish(flushCache: Bool = true) async {
        stop()
        for task in Array(active.values) { await task.value }
        await rebuilding?.task.value
        if flushCache { await products.finish() }
    }

    package func invalidate(_ change: DocumentChange) async {
        guard !stopped, !change.affected.isEmpty else { return }
        let superseded = rebuilding.flatMap { work in
            change.revision > work.revision && !work.addresses.isDisjoint(with: change.affected) ? work : nil
        }
        superseded?.task.cancel()
        entityIndex.invalidate(change.affected)
        editRevision = max(editRevision, change.revision)
        for address in change.affected {
            required[address] = max(required[address, default: 0], change.revision)
            dirty[address] = required[address]
            active[address]?.cancel()
            failures[address] = nil
        }
        complete.subtract(change.affected)
        missing.subtract(change.affected)
        rebuildFailed = false
        await renderer.invalidate(change.affected, documentRevision: change.revision)
        if change.revision > documentView.revision {
            previousView = superseded?.previous ?? documentView
            documentView = change.view
        }
        pump()
        await report(force: true)
    }

    package func retry() async {
        guard !stopped else { return }
        failures.removeAll()
        rebuildFailed = false
        pending = requested.reversed()
        pump()
        await report(force: true)
    }

    package nonisolated func entityColumns(for ray: BlockRay, limit: Double) -> [ColumnAddress] {
        entityIndex.columns(for: ray, limit: limit)
    }

    private func rebuild(_ addresses: Set<ColumnAddress>, view: DocumentView, previous: DocumentView?) async {
        await rebuildProducts(addresses, view: view, previous: previous)
        rebuilding = nil
        pump()
        await report(force: true)
    }

    private func rebuildProducts(_ addresses: Set<ColumnAddress>, view: DocumentView, previous: DocumentView?) async {
        do {
            try Task.checkCancellation()
            let products = products
            let ordered = addresses.sorted()
            let packets = try await withThrowingTaskGroup(of: PreparedTerrain?.self) { group in
                var next = 0
                var result: [PreparedTerrain] = []
                func enqueue() {
                    guard next < ordered.count else { return }
                    let address = ordered[next]
                    next += 1
                    group.addTask { try await products.prepare(address, using: view, previous: previous) }
                }
                for _ in 0..<min(4, ordered.count) { enqueue() }
                while let packet = try await group.next() {
                    try Task.checkCancellation()
                    if let packet { result.append(packet) }
                    enqueue()
                }
                return result
            }
            try Task.checkCancellation()
            guard !stopped, !suspended else { return }
            let present = Set(packets.map(\.packet.address))
            let accepted = try await renderer.install(packets.map(\.packet), removing: addresses.subtracting(present), documentRevision: view.revision)
            guard !stopped, accepted != nil else { return }
            for prepared in packets where required[prepared.packet.address, default: 0] <= view.revision {
                sourceIssues[prepared.packet.address] = prepared.packet.issues.isEmpty ? nil : prepared.packet.issues
            }
            for address in addresses where required[address, default: 0] <= view.revision {
                dirty[address] = nil
                if desired.contains(address) {
                    if present.contains(address) {
                        complete.insert(address)
                    } else {
                        missing.insert(address)
                        sourceIssues[address] = nil
                    }
                }
            }
            for prepared in packets where required[prepared.packet.address, default: 0] <= view.revision {
                entityIndex.remember(prepared.packet)
            }
            meshMilliseconds += packets.reduce(0) { $0 + $1.meshMilliseconds }
            await report(force: true)
        } catch is CancellationError {
        } catch {
            guard !stopped, !suspended, !Task.isCancelled else { return }
            rebuildFailed = true
            if let address = addresses.sorted().first { failures[address] = error.localizedDescription }
            await report(force: true)
        }
    }

    private func wants(_ address: ColumnAddress) -> Bool {
        !stopped && !suspended && !Task.isCancelled && desired.contains(address)
    }

    private func pump() {
        guard !stopped, !suspended, settledRevision == revision, documentView.revision == editRevision else { return }
        if rebuilding == nil, !rebuildFailed {
            let group = Set(dirty.keys).intersection(retained)
            if !group.isEmpty {
                let view = documentView
                let previous = previousView
                previousView = nil
                let task = Task { await rebuild(group, view: view, previous: previous) }
                rebuilding = Rebuild(task: task, addresses: group, revision: view.revision, previous: previous)
            }
        }
        guard rebuilding == nil else { return }
        while active.count < 4, let address = pending.popLast() {
            if active[address] == nil && dirty[address] == nil && !complete.contains(address) && !missing.contains(address) && failures[address] == nil {
                active[address] = Task { await prepare(address) }
            }
        }
    }

    private func prepare(_ address: ColumnAddress) async {
        await prepareProduct(address)
        active[address] = nil
        if !stopped, desired.contains(address), !complete.contains(address), !missing.contains(address), failures[address] == nil, dirty[address] == nil {
            pending.append(address)
        }
        pump()
        await report(force: active.isEmpty)
    }

    private func prepareProduct(_ address: ColumnAddress) async {
        do {
            guard wants(address) else { return }
            let prepared = try await products.prepare(address, using: documentView)
            guard wants(address) else { return }
            if let prepared {
                let packet = prepared.packet
                let accepted = try await renderer.install([packet], documentRevision: prepared.documentRevision)
                guard wants(address), accepted != nil, prepared.documentRevision >= required[address, default: 0], dirty[address] == nil else { return }
                complete.insert(address)
                entityIndex.remember(packet)
                approximations.formUnion(packet.approximateStates)
                sourceIssues[address] = packet.issues.isEmpty ? nil : packet.issues
                meshMilliseconds += prepared.meshMilliseconds
            } else {
                missing.insert(address)
            }
        } catch is CancellationError {
        } catch {
            guard wants(address), dirty[address] == nil else { return }
            failures[address] = error.localizedDescription
            await report(force: true)
        }
    }

    private func report(force: Bool = false) async {
        let now = CACurrentMediaTime()
        if completeRadiusMilliseconds == nil, !desired.isEmpty, desired.isSubset(of: complete.union(missing)) {
            completeRadiusMilliseconds = (now - startedAt) * 1000
        }
        guard force || now - lastStatus >= 0.2 else { return }
        lastStatus = now
        let request = revision
        let status = await statistics()
        guard !stopped, request == revision else { return }
        await publish(status)
    }

    package func statistics() async -> StreamingStatus {
        let source = await products.statistics()
        return StreamingStatus(
            loaded: complete.intersection(desired).count, requested: desired.count,
            missing: missing.intersection(desired).count, active: active.count + (rebuilding == nil ? 0 : 1), readCount: source.sourceReads,
            reuseCount: source.sourceReuse,
            meshMilliseconds: meshMilliseconds, cpuBytes: source.sourceBytes, approximateStates: approximations.sorted(), products: source,
            completeRadiusMilliseconds: completeRadiusMilliseconds,
            errors: requested.compactMap { address in failures[address].map { "\(address.x), \(address.z): \($0)" } }.prefix(12).map { $0 },
            issues: requested.flatMap { sourceIssues[$0, default: []].sorted() }.prefix(32).map { $0 }, failed: desired.intersection(failures.keys).count,
            center: center)
    }
}
