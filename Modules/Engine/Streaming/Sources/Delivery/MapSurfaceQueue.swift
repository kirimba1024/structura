import WorldModel
import Foundation
import Synchronization

final class MapSurfaceQueue: Sendable {
    struct Request: Sendable {
        let source: MapSurfaceSource
        let id: UInt64
        let signature: MapSurfaceSource.Signature
        let bytes: Int
        let queued: Double
    }
    private struct State {
        var sources: [ColumnAddress: Request] = [:]
        var signatures: [ColumnAddress: (UInt64,MapSurfaceSource.Signature)] = [:]
        var order: [ColumnAddress] = []
        var head = 0
        var bytes = 0
        var activeBytes = 0
        var serial: UInt64 = 0
        var center = ColumnAddress(x: 0,z: 0)
        var stopped = false
        var task: Task<Void,Never>?
        var metrics = MapSurfaceSourceMetrics()

        func contains(_ address: ColumnAddress) -> Bool {
            abs(address.x-center.x) <= TerrainRange.chunks+2 && abs(address.z-center.z) <= TerrainRange.chunks+2
        }
        mutating func discard(_ addresses: Set<ColumnAddress>?) {
            guard let addresses else {
                sources.removeAll(); signatures.removeAll(); order.removeAll(); head = 0; bytes = 0
                return
            }
            for address in addresses {
                bytes -= sources.removeValue(forKey: address)?.bytes ?? 0
                signatures[address] = nil
            }
        }
    }
    private let state = Mutex(State())

    func offer(_ source: MapSurfaceSource,start: @Sendable () -> Task<Void,Never>) {
        let address = source.address,signature = source.signature,bytes = source.byteCount
        state.withLock { value in
            guard !value.stopped,value.contains(address),value.signatures[address]?.1 != signature else { return }
            value.serial &+= 1
            let request = Request(source: source,id: value.serial,signature: signature,bytes: bytes,queued: ProcessInfo.processInfo.systemUptime)
            value.signatures[address] = (request.id,signature)
            if value.sources[address] == nil { value.order.append(address) }
            value.bytes += bytes-(value.sources[address]?.bytes ?? 0)
            value.sources[address] = request
            while value.bytes+value.activeBytes > 64 << 20,
                  let address = value.sources.keys.max(by: {
                      abs($0.x-value.center.x)+abs($0.z-value.center.z) < abs($1.x-value.center.x)+abs($1.z-value.center.z)
                  }) {
                value.discard([address]); value.metrics.dropped += 1
            }
            value.metrics.peakPendingBytes = max(value.metrics.peakPendingBytes,value.bytes+value.activeBytes)
            if value.task == nil,!value.sources.isEmpty { value.task = start() }
        }
    }

    func next() -> Request? {
        state.withLock { value in
            value.activeBytes = 0
            while !value.stopped,value.head < value.order.count {
                let address = value.order[value.head]
                value.head += 1
                if value.head > 4096 { value.order.removeFirst(value.head); value.head = 0 }
                if let request = value.sources.removeValue(forKey: address) {
                    value.bytes -= request.bytes; value.activeBytes = request.bytes
                    value.metrics.lastQueueMilliseconds = (ProcessInfo.processInfo.systemUptime-request.queued)*1000
                    return request
                }
            }
            value.order.removeAll(); value.head = 0; value.task = nil
            return nil
        }
    }

    func accepts(_ request: Request) -> Bool {
        state.withLock { !$0.stopped && $0.contains(request.source.address) && $0.signatures[request.source.address]?.0 == request.id }
    }

    func publish(_ request: Request,_ body: () -> Void) {
        state.withLock { value in
            guard !value.stopped,value.contains(request.source.address),value.signatures[request.source.address]?.0 == request.id else { return }
            body()
        }
    }

    func failed(_ request: Request) {
        state.withLock { if $0.signatures[request.source.address]?.0 == request.id { $0.signatures[request.source.address] = nil } }
    }

    func invalidate(_ addresses: Set<ColumnAddress>?) { state.withLock { $0.discard(addresses) } }

    func setCenter(_ center: ColumnAddress) {
        state.withLock { value in
            value.center = center
            value.discard(Set(value.signatures.keys.filter { !value.contains($0) }))
        }
    }

    var task: Task<Void,Never>? { state.withLock { $0.task } }
    var statistics: MapSurfaceSourceMetrics {
        state.withLock { value in
            var metrics = value.metrics
            metrics.pending = value.sources.count+(value.activeBytes > 0 ? 1 : 0)
            metrics.pendingBytes = value.bytes+value.activeBytes
            return metrics
        }
    }

    func stop() {
        let task = state.withLock { value in
            value.stopped = true; value.discard(nil)
            return value.task
        }
        task?.cancel()
    }
}
