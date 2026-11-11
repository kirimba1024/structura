import Assets
import Document
import Foundation
import Meshing
import Voxel
import WorldModel

extension EditingSession {
    package func updateIsolationGeometry(retry: Bool = true) {
        guard !retired, let bounds = isolation, let materials = exportMaterials else {
            isolationWork.cancel()
            isolatedTerrain = nil
            return
        }
        let document = document
        let pool = previewPool
        let show = showIsolation
        let entity = isolationEntity
        isolationWork.start { [self] ticket in
            do {
                let view = await document.snapshot()
                guard isolationWork.accepts(ticket), isolation == bounds else { return }
                let baseline = isolationBaseline ?? view
                isolationBaseline = baseline
                let candidates = Set(view.pages.keys).union(baseline.pages.keys).union(view.entities.keys).union(baseline.entities.keys).union(
                    view.created.keys
                ).union(baseline.created.keys)
                let changes = Set(candidates.filter { view.digests[$0] != baseline.digests[$0] || (view.created[$0] != nil) != (baseline.created[$0] != nil) })
                let addresses = Set(bounds.columns).union(changes)
                var current: [ColumnAddress: ChunkColumn] = [:]
                var previous: [ColumnAddress: ChunkColumn] = [:]
                for address in addresses.sorted() {
                    try Task.checkCancellation()
                    let column = try await document.column(address, view: view)
                    if entity == nil {
                        guard let column, column.isFullyGenerated else {
                            throw WorldError.invalid(
                                "Isolate needs a fully available chunk at \(address.x), \(address.z). Select a smaller region or reopen the world")
                        }
                    }
                    current[address] = column
                    if changes.contains(address) {
                        let before = try await document.column(address, view: baseline)
                        guard entity != nil || before != nil || view.created[address] != nil else {
                            throw WorldError.invalid("The isolated region's original chunk is unavailable")
                        }
                        previous[address] = before
                    }
                }
                let columns = current
                let old = previous
                let prepared = try await pool.runCancellable { check in
                    try IsolationMesher.prepare(
                        in: bounds, entity: entity, changes: changes, columns: columns, previous: old, materials: materials,
                        faceLimit: SelectionModel.faceLimit, check: check)
                }
                guard isolationWork.accepts(ticket), isolation == bounds, await document.revision == view.revision else { return }
                let ready = try await show(prepared.packets)
                guard isolationWork.accepts(ticket), isolation == bounds, await document.revision == view.revision else { return }
                isolationMask = prepared.mask
                isolatedTerrain = ready
            } catch is CancellationError {
                guard isolationWork.accepts(ticket), isolation == bounds else { return }
                if retry {
                    updateIsolationGeometry(retry: false)
                } else {
                    fail(WorldError.invalid("The isolated view could not read a stable source. Return to the world and isolate again"))
                }
            } catch {
                if isolationWork.accepts(ticket) {
                    isolatedTerrain = nil
                    fail(error)
                }
            }
        }
    }
}
