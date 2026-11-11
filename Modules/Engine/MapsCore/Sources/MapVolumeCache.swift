import Foundation
import Meshing
import Synchronization
import WorldModel

package final class MapVolumeCache: Sendable {
    private struct Entry {
        let digest: Data
        let volume: MapColumnVolume
        var bytes: Int { volume.byteCount + RecencyOrder<ColumnAddress>.entryBytes }
    }
    private struct State {
        var entries: [ColumnAddress: Entry] = [:]
        var bytes = 0
        var order = RecencyOrder<ColumnAddress>()
        var hits = 0
    }
    private let state = Mutex(State())
    private let byteLimit: Int

    package init(byteLimit: Int = 128 << 20) { self.byteLimit = max(0, byteLimit) }

    package func volume(at address: ColumnAddress, digest: Data) -> MapColumnVolume? {
        state.withLock { state in
            guard let entry = state.entries[address], entry.digest == digest else { return nil }
            state.hits += 1
            state.order.touch(address)
            return entry.volume
        }
    }

    package func remember(_ volume: MapColumnVolume, digest: Data) {
        state.withLock { state in
            let entry = Entry(digest: digest, volume: volume)
            state.bytes += entry.bytes - (state.entries[volume.address]?.bytes ?? 0)
            state.entries[volume.address] = entry
            state.order.touch(volume.address)
            while state.bytes > byteLimit, let oldest = state.order.oldest {
                state.bytes -= state.entries.removeValue(forKey: oldest)!.bytes
                state.order.remove(oldest)
            }
        }
    }

    package func invalidate(_ addresses: Set<ColumnAddress>?) {
        state.withLock { state in
            guard let addresses else {
                state.entries.removeAll()
                state.order.removeAll()
                state.bytes = 0
                return
            }
            for address in addresses {
                state.bytes -= state.entries.removeValue(forKey: address)?.bytes ?? 0
                state.order.remove(address)
            }
        }
    }

    package func setCenter(_ center: ColumnAddress) {
        state.withLock { state in
            for address in Array(state.entries.keys)
            where
                abs(address.x - center.x) > TerrainRange.chunks + 2 || abs(address.z - center.z) > TerrainRange.chunks + 2
            {
                state.bytes -= state.entries.removeValue(forKey: address)!.bytes
                state.order.remove(address)
            }
        }
    }

    package var statistics: (entries: Int, bytes: Int, hits: Int) {
        state.withLock { ($0.entries.count, $0.bytes, $0.hits) }
    }
}
